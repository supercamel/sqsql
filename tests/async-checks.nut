// Shared async API contract for SQLite and all three live servers.
local sql = import("../sqsql.nut")
local GLib = import("GLib")
local Gio = import("Gio")

local fails = async function(task, expected) {
    try { await task }
    catch (e) {
        if (!e.tostring().contains(expected)) throw e
        return e
    }
    throw "expected failure containing " + expected
}

local checkSession = async function(opt) {
    local db = await sql.connectAsync(opt)
    local pg = opt.driver == "postgres"
    local insert = "INSERT INTO items VALUES (" + (pg ? "$1" : "?") + ")"
    await db.execute("CREATE TEMPORARY TABLE items (n INTEGER PRIMARY KEY)")
    await fails(db.execute("SELECT 1", [{}]), "parameter type")
    local params = [1]
    local writing = db.execute(insert, params)
    params.clear()
    local result = await writing
    assert(result.affectedRows == 1)
    assert((await db.one("SELECT n FROM items WHERE n = 0")) == null)
    assert((await db.scalar("SELECT NULL")) == null)
    local txHandle
    local value = await db.transaction(async function(tx) {
        txHandle = tx
        await tx.execute(insert, [2])
        await sqgi.sleep(1)
        await fails(db.query("SELECT 1"), "busy")
        await fails(db.close(), "busy")
        await fails(tx.transaction(@(_) 0), "nested")
        return await tx.scalar("SELECT count(*) FROM items")
    })
    assert(value == 2 && txHandle.isClosed())
    await fails(txHandle.execute(insert, [3]), "expired")
    assert((await db.transaction(@(_) 37)) == 37)
    // A callback may return a row with a column named after a table method.
    local record = {get = 11, rawget = 22}
    assert((await db.transaction(@(_) record)) == record)

    local sentinel = {message = "stop"}, caught = null
    try {
        await db.transaction(async function(tx) {
            await tx.execute(insert, [3])
            throw sentinel
        })
    } catch (e) { caught = e }
    assert(caught == sentinel)
    local duplicate = null
    try {
        await db.transaction(async function(tx) {
            await tx.execute(insert, [3])
            await tx.execute(insert, [1])
        })
    } catch (e) { duplicate = e }
    assert(duplicate != null && (opt.driver == "sqlite" ? duplicate.code == 19 :
        duplicate.sqlstate == (pg ? "23505" : "23000")))

    // The forgotten write must finish before rollback starts.
    await fails(db.transaction(function(tx) {
        tx.execute(insert, [4])
    }), "pending")
    // Cancelling the wait while the callback is suspended must not allow
    // the coroutine to go on and commit the insert.
    local ready = sqgi.Task(), proceed = sqgi.Task()
    local transaction = db.transaction(async function(tx) {
        await tx.execute(insert, [5])
        ready.resolve(null)
        await proceed
    })
    await ready
    transaction.cancel("stop")
    caught = null
    try { await transaction } catch (e) { caught = e }
    assert(caught.__cancelled && caught.reason == "stop")
    // The callback is still blocked. Rejection of the public task must
    // leave the connection reserved, including for concurrent idle waiters.
    local firstIdle = db.waitIdle(), secondIdle = db.waitIdle()
    await fails(db.close(), "busy")
    await fails(db.scalar("SELECT 1"), "busy")
    proceed.resolve(null)
    // Task cancellation is immediate. Wait for the actual ROLLBACK.
    await sqgi.all([firstIdle, secondIdle])
    await db.waitIdle()
    local rows = await db.query("SELECT n, n FROM items ORDER BY n")
    assert(rows.len() == 2 && rows[0].n == 1 && rows[1].n_2 == 2)

    local pending = db.one("SELECT 42 AS answer")
    await fails(db.query("SELECT 0"), "busy")
    assert((await pending).answer == 42)
    await db.close()
    await db.close()
    assert(db.isClosed())
    await fails(db.scalar("SELECT 1"), "closed")

    local scoped
    caught = null
    try {
        await sql.withConnectionAsync(opt, async function(conn) {
            scoped = conn
            await conn.scalar("SELECT 1")
            throw sentinel
        })
    } catch (e) { caught = e }
    assert(caught == sentinel && scoped.isClosed())

    local results = await sqgi.all([
        sql.withConnectionAsync(opt, @(conn) conn.scalar("SELECT 11")),
        sql.withConnectionAsync(opt, @(conn) conn.scalar("SELECT 22"))
    ])
    assert(results[0] == 11 && results[1] == 22)
}

local checkNetwork = async function(opt) {
    local pg = opt.driver == "postgres"
    local slow = pg ? "SELECT pg_sleep(0.15)" : "SELECT SLEEP(0.15)"
    local text = array(131076, "x").join("")
    local options = clone opt
    if ("tlsCAFile" in options) {
        local untrusted = clone options, rejected = null
        delete untrusted.tlsCAFile
        try {
            local unexpected = await sql.connectAsync(untrusted)
            await unexpected.close()
        } catch (e) { rejected = e }
        assert(rejected instanceof sqgi.GError && rejected.domain == "g-tls-error-quark" &&
            rejected.code == Gio.TlsError.bad_certificate, "expected TLS certificate error, got " + rejected)
    }
    options.cancellable <- Gio.Cancellable.new()
    local db = await sql.connectAsync(options)
    local echo = pg ? "SELECT $1::text" : "SELECT ?"
    assert((await db.scalar(echo, [text])) == text, "large async query lost data")
    local rows = await db.query("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM r WHERE n<600) " +
        "SELECT n, repeat('z', 256) AS payload FROM r ORDER BY n")
    assert(rows.len() == 600 && rows[599].n == 600 && rows[599].payload.len() == 256)
    local pending = db.query(slow)
    await sqgi.sleep(5)
    await fails(db.query("SELECT 2"), "busy")
    await pending

    pending = db.query(slow)
    await sqgi.sleep(5)
    options.cancellable.cancel()
    local cancelled = null
    try { await pending } catch (e) { cancelled = e }
    assert(cancelled instanceof sqgi.GError && cancelled.code == Gio.IOErrorEnum.cancelled,
        "expected cancelled query, got " + cancelled)
    assert(db.isClosed())
    cancelled = null
    try { await sql.connectAsync(options) } catch (e) { cancelled = e }
    assert(cancelled instanceof sqgi.GError && cancelled.code == Gio.IOErrorEnum.cancelled,
        "expected cancelled connect, got " + cancelled)
}

return function(opt, extra = null) {
    local loop = GLib.MainLoop.new(null, false)
    local done = false, failure = null
    local run = async function() {
        try {
            await checkSession(opt)
            if (extra != null) await extra(fails)
            else await checkNetwork(opt)
        } catch (e) { failure = e }
        done = true
        loop.quit()
    }
    local watchdog = sqgi.timeout_add(30000, function() { loop.quit(); return false })
    run()
    if (!done) loop.run()
    if (!done) throw "async tests timed out"
    sqgi.source_remove(watchdog)
    if (failure != null) throw failure
    print(opt.driver + " async passed\n")
}
