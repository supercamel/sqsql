local sql = import("../sqsql.nut")
local GLib = import("GLib")
local Gio = import("Gio")
local checkAsync = import("async-checks.nut")

checkAsync({driver = "sqlite"}, async function(fails) {
    await fails(sql.connectAsync({driver = "unknown"}), "driver")
    await sql.withConnectionAsync({driver = "sqlite"}, async function(db) {
        local text = "Café 🐿\n\r\0\xff" + array(131076, "x").join("")
        local row = await db.one("SELECT ? AS s, ? AS i, ? AS f, x'ff000a' AS b",
            [text, -9223372036854775807-1, 1.0])
        assert(row.s == text && row.i == -9223372036854775807-1)
        assert(typeof row.f == "float" && row.b == "\xff\0\n")
        local inf = GLib.ascii_strtod("inf")[0]
        row = await db.one("SELECT ? AS a, -1e999 AS b", [inf])
        assert(row.a == inf && row.b == -inf)

        await db.execute("CREATE TABLE items(n INTEGER UNIQUE ON CONFLICT ROLLBACK)")
        await fails(db.transaction(async function(tx) {
            await tx.execute("INSERT INTO items VALUES (1)")
            try { await tx.execute("INSERT INTO items VALUES (1)") } catch (_) {}
            await tx.execute("INSERT INTO items VALUES (2)")
        }), "aborted")
        assert((await db.scalar("SELECT count(*) FROM items")) == 0)
    })

    // Only the main loop can release this lock. A synchronous sqlite3_step
    // would time out before the timer could run.
    local folder = GLib.dir_make_tmp("sqsql-async-XXXXXX")
    local file = Gio.File.new_for_path(folder).get_child("café.db")
    local opt = {driver = "sqlite", database = file.get_path(), timeout = 2}
    local first = sql.connect(opt)
    try {
        first.execute("CREATE TABLE t(n INTEGER)")
        first.execute("BEGIN IMMEDIATE")
        await sql.withConnectionAsync(opt, async function(second) {
            local write = second.execute("INSERT INTO t VALUES (7)")
            await sqgi.sleep(30)
            first.execute("ROLLBACK")
            assert((await write).affectedRows == 1)
        })
        assert(first.scalar("SELECT n FROM t") == 7)
    } catch (e) {
        first.close()
        GLib.unlink(opt.database)
        GLib.rmdir(folder)
        throw e
    }
    first.close()
    assert(GLib.unlink(opt.database) == 0 && GLib.rmdir(folder) == 0)

    local options = {driver = "postgres", user = "u", tls = false}
    local input = Gio.MemoryInputStream.new_from_bytes(
        GLib.Bytes.new("R\0\0\0\x08\0\0\0\0Z\0\0\0\x05IT\0"))
    local sink = Gio.MemoryOutputStream.new_resizable()
    local io = Gio.SimpleIOStream.new(input, Gio.BufferedOutputStream.new_sized(sink, 4096))
    local db = await sql.connectStreamAsync(io, options)
    assert(sink.get_data_size() > 0)
    await fails(db.query("SELECT 1"), "unexpected end")
    assert(db.isClosed() && io.is_closed())
})
