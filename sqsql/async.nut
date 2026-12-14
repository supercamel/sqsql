// Run the same protocol and transaction code on a Squirrel coroutine. Only
// the I/O boundary suspends. Resume errors at the call site so the normal
// rollback, framing and connection cleanup paths still run.
local Gio = import("Gio")
local GLib = import("GLib")
local dir = import("system").paths.get("script_dir", GLib.path_get_dirname(__FILE__)) + "/"
local wire = import(dir + "wire.nut")

local drive = async function(body) {
    local thread = newthread(function() {
        try { return {value = body()} }
        catch (e) { return {error = e} }
    })
    local step = thread.call()
    while (thread.getstatus() == "suspended") {
        local value
        try { value = await step }
        catch (e) {
            step = thread.wakeupthrow(e)
            continue
        }
        step = thread.wakeup(value)
    }
    if ("error" in step) throw step.error
    return step.value
}

// Cancelling an SQGI task rejects the caller's wait immediately. The
// coroutine still runs, so check cancellation before handing out a new
// connection or committing a callback's writes.
local function trackCancellation(task, state) {
    local cancel = task.cancel
    task.cancel <- function(reason = null) {
        state.cancelled = true
        return cancel.call(this, reason)
    }
    return task
}

// Use the callback form to pass through the caller's Gio.Cancellable.
// SQGI's automatic wrappers otherwise install a fresh one per operation.
local function openSocket(opt) {
    local client = wire.socketClient(opt)
    if (opt.socket == null)
        return suspend(sqgi.gio_async(
            @(_, cb) client.connect_to_host_async(opt.host, opt.port, opt.cancellable, cb),
            @(r) client.connect_to_host_finish(r)))
    local address = wire.socketAddress(opt)
    return suspend(sqgi.gio_async(
        @(_, cb) client.connect_async(address, opt.cancellable, cb),
        @(r) client.connect_finish(r)))
}

local function writeAll(output, bytes, cancel = null) {
    // Gio borrows the string until completion. Keep it on this suspended
    // stack and let write_all_async handle partial writes (including TLS).
    local written = suspend(sqgi.gio_async(
        @(_, cb) output.write_all_async(bytes, 0, cancel, cb),
        @(r) output.write_all_finish(r)))
    if (written != bytes.len()) throw "SQL: short write"
    suspend(sqgi.gio_async(@(_, cb) output.flush_async(0, cancel, cb),
        @(r) output.flush_finish(r)))
}

local Stream = class extends wire.Stream {
    _ahead = false
    _data = ""
    _pos = 0

    constructor(connection, opt) {
        base.constructor(connection, opt)
        // Allow timers and other connections to progress during SCRAM.
        local token = cancel
        pause = function() {
            suspend(sqgi.sleep(0))
            if (token != null) token.set_error_if_cancelled()
        }
    }

    function handshake() {
        local tls = io, token = cancel
        suspend(sqgi.gio_async(@(_, cb) tls.handshake_async(0, token, cb),
            @(r) tls.handshake_finish(r)))
    }

    function verify(store, peer, identity) {
        local token = cancel
        return suspend(sqgi.gio_async(
            @(_, cb) store.verify_chain_async(peer, Gio.TLS_DATABASE_PURPOSE_AUTHENTICATE_SERVER,
                identity, null, 0, token, cb),
            @(r) store.verify_chain_finish(r)))
    }

    function close() {
        suspend(io.close_async(0))
    }

    function buffer() {
        // Don't read past the server's TLS switch. Afterwards one async read
        // can satisfy many small protocol reads without scheduling per field.
        _ahead = true
    }

    function chunk(n) {
        if (_pos == _data.len()) {
            local source = input, size = _ahead ? 65536 : n, token = cancel
            local bytes = suspend(sqgi.gio_async(
                @(_, cb) source.read_bytes_async(size, 0, token, cb),
                @(r) source.read_bytes_finish(r)))
            _data = bytes.get_data()
            _pos = 0
        }
        if (n > _data.len() - _pos) n = _data.len() - _pos
        _pos += n
        return _data.slice(_pos - n, _pos)
    }

    function write(bytes) {
        pending = true
        writeAll(output, bytes, cancel)
    }
}

// An async callback may also return a plain value. In SQGI awaiting an
// integer would sleep for that many milliseconds.
local function invoke(callback, db) {
    local value = callback(db)
    return typeof value == "table" ? suspend(value) : value
}

local Connection
Connection = class {
    _db = null
    _active = null

    constructor(db) {
        _db = db
    }

    function isClosed() {
        return _db == null || _db.isClosed()
    }

    async function waitIdle() {
        if (_active != null) await _active
    }

    function _release() {
        local done = _active
        _active = null
        done.resolve(null)
    }

    async function _run(operation) {
        if (_active != null) throw "SQL: connection is busy"
        if (_db == null) throw "SQL: transaction handle has expired"
        _active = sqgi.Task()
        local value, db = _db
        try { value = await drive(@() operation(db)) }
        catch (e) {
            _release()
            throw e
        }
        _release()
        return value
    }

    function close() {
        return _run(@(db) db.close())
    }

    function execute(sql, params = []) {
        return _run(@(db) db.execute(sql, params))
    }

    function query(sql, params = []) {
        return _run(@(db) db.query(sql, params))
    }

    function one(sql, params = []) {
        return _run(@(db) db.one(sql, params))
    }

    function scalar(sql, params = []) {
        return _run(@(db) db.scalar(sql, params))
    }

    function transaction(callback) {
        // Reserve the parent until COMMIT/ROLLBACK. Only the callback's
        // temporary handle may issue statements during the transaction.
        local state = {cancelled = false}
        local task = _run(function(db) {
            return db.transaction(function(session) {
                if (state.cancelled) throw "SQL: transaction cancelled"
                local tx = Connection(session), value
                try { value = invoke(callback, tx) }
                catch (e) {
                    tx._expire()
                    throw e
                }
                if (tx._expire()) throw "SQL: transaction callback left an operation pending"
                if (state.cancelled) throw "SQL: transaction cancelled"
                return value
            })
        })
        return trackCancellation(task, state)
    }

    function _expire() {
        _db = null
        if (_active == null) return false
        suspend(_active)
        return true
    }
}

local function usingConnection(db, callback) {
    local value
    try {
        value = invoke(callback, db)
        if (db._active != null) throw "SQL: connection callback left an operation pending"
    } catch (e) {
        if (db._active != null) suspend(db._active)
        try { suspend(db.close()) } catch (_) {}
        throw e
    }
    suspend(db.close())
    return value
}

local function connect(open, callback = null) {
    local state = {cancelled = false}
    local task = drive(function() {
        local session = open()
        if (state.cancelled) return session.close()
        local db = Connection(session)
        return callback == null ? db : usingConnection(db, callback)
    })
    return trackCancellation(task, state)
}

return {
    connect = connect, Stream = Stream, openSocket = openSocket, writeAll = writeAll
}
