// Binary protocol primitives. SQGI strings can contain arbitrary bytes.
local Gio = import("Gio")
local GLib = import("GLib")

// Squirrel's numeric conversions accept a prefix and can silently clamp overflow.
// GLib checks the full decimal and range, but its C strings end at the first NUL.
local function integerValue(text, unsigned = false) {
    if (text.contains("\0")) throw "SQL: invalid integer"
    try {
        if (unsigned) {
            // SQGI represents a guint64 with its high bit set as a negative integer.
            local n = GLib.ascii_string_to_unsigned(text, 10, 0, -1)
            return n < 0 ? text : n
        }
        return GLib.ascii_string_to_signed(text, 10, -9223372036854775807-1, 9223372036854775807)
    } catch (e) {
        if (!(e instanceof sqgi.GError)) throw e
        throw "SQL: invalid integer"
    }
}

local function floatValue(text) {
    if (!text.len() || text.contains("\0")) throw "SQL: invalid float"
    local parsed = GLib.ascii_strtod(text)
    if (parsed[1].len() || !isfinite(parsed[0])) throw "SQL: invalid float"
    return parsed[0]
}

local function le(value, width) {
    local s = ""
    for (local i = 0; i < width; i++) {
        s += (value & 255).tochar()
        value = value >>> 8
    }
    return s
}

local function be(value, width) {
    local s = ""
    for (local i = 0; i < width; i++) {
        s = (value & 255).tochar() + s
        value = value >>> 8
    }
    return s
}

local Reader = class {
    data = null
    pos = 0
    end = 0 // exclusive, even when data contains other packets

    constructor(bytes = "") {
        data = bytes
        end = bytes.len()
    }

    function left() {
        return end - pos
    }

    function skip(n) {
        if (n < 0 || n > end - pos) throw "SQL: truncated field"
        pos += n
    }

    function take(n) {
        local start = pos
        skip(n)
        return data.slice(start, pos)
    }

    function byte() {
        if (pos >= end) throw "SQL: missing byte"
        return data[pos++]
    }

    function little(width) {
        if (width < 0 || width > end - pos) throw "SQL: truncated integer"
        local n = 0
        for (local i = 0; i < width; i++) n = n | (data[pos++] << (8 * i))
        return n
    }

    function big(width) {
        if (width < 0 || width > end - pos) throw "SQL: truncated integer"
        local n = 0
        for (local i = 0; i < width; i++) n = (n << 8) | data[pos++]
        return n
    }

    function cstring() {
        local bytes = data, i = pos, limit = end
        while (i < limit && bytes[i] != 0) ++i
        if (i >= limit) throw "SQL: missing string terminator"
        local value = bytes.slice(pos, i)
        pos = i + 1
        return value
    }

    function finish() {
        if (pos != end) throw "SQL: unexpected trailing bytes"
    }
}

local ServerError = class {
    sqlstate = null
    code = null
    message = null

    constructor(state, number, text) {
        sqlstate = state
        code = number
        message = text
    }

    function _tostring() {
        return "SQL " + (sqlstate == null ? "error" : sqlstate) + (code == null ? "" : " (" + code + ")") + ": " + message
    }
}

local function socketClient(opt) {
    local client = Gio.SocketClient.new()
    client.set_enable_proxy(false)
    client.set_timeout(opt.timeout)
    return client
}

local function socketAddress(opt) {
    if (import("system").os.name == "windows")
        throw "SQL: use host and port for TCP on Windows"
    return Gio.UnixSocketAddress.new(opt.socket)
}

local function openSocket(opt) {
    local client = socketClient(opt)
    if (opt.socket == null)
        return client.connect_to_host(opt.host, opt.port, opt.cancellable)

    // Gio's synchronous connect method is hidden by SQGI's signal helper.
    // Run just the socket operation on a private context, leaving any UI loop alone.
    local address = socketAddress(opt)
    local context = GLib.MainContext.new(), result = null
    context.push_thread_default()
    try {
        client.connect_async(address, opt.cancellable, function(source, res) { result = res })
        while (result == null) context.iteration(true)
    } catch (e) {
        context.pop_thread_default()
        throw e
    }
    context.pop_thread_default()
    return client.connect_finish(result)
}

local maxMessageSize = 64 * 1024 * 1024

local Stream = class {
    io = null
    input = null
    output = null
    cancel = null
    pause = null
    secure = false
    pending = false
    flushWrites = true
    _ahead = false
    _data = ""
    _pos = 0

    constructor(connection, opt) {
        cancel = opt.cancellable
        secure = opt.socket != null
        bind(connection)
    }

    function bind(connection) {
        io = connection
        input = io.get_input_stream()
        output = io.get_output_stream()
    }

    function startTLS(opt) {
        local identity = Gio.NetworkAddress.new(opt.host, opt.port)
        bind(Gio.TlsClientConnection.new(io, identity))
        if (opt.tlsCAFile != null)
            io.set_database(Gio.TlsFileDatabase.new(GLib.canonicalize_filename(opt.tlsCAFile, null)))
        handshake()
        // A resumed TLS session can reuse a trust decision from a connection
        // with a different CA file. Check this connection's trust store and
        // identity before the protocol sends credentials.
        local peer = io.get_peer_certificate(), store = io.get_database()
        if (peer == null || store == null || verify(store, peer, identity) != 0)
            throw sqgi.GError("g-tls-error-quark", Gio.TlsError.bad_certificate,
                "Server certificate is not trusted for this connection")
        secure = true
    }

    function handshake() {
        io.handshake(cancel)
    }

    function verify(store, peer, identity) {
        return store.verify_chain(peer, Gio.TLS_DATABASE_PURPOSE_AUTHENTICATE_SERVER,
            identity, null, 0, cancel)
    }

    function close() {
        io.close(null)
    }

    function buffer() {
        // Until the TLS switch is settled, read exactly the requested bytes.
        // Afterwards both transports can decode many fields per Gio read.
        _ahead = true
    }

    function chunk(n) {
        return input.read_bytes(n, cancel).get_data()
    }

    // PostgreSQL frames have a one-byte tag and a four-byte network-order
    // size. The size includes its own four bytes but excludes the tag.
    function readPostgresMessage(reader) {
        local data = _data, p = _pos
        if (data.len() - p < 5) {
            data = read(5)
            p = 0
        } else _pos = p + 5
        local size = (data[p+1] << 24) | (data[p+2] << 16) | (data[p+3] << 8) | data[p+4]
        readInto(reader, size - 4)
        return data[p]
    }

    // Borrow a contiguous range from the immutable input string. Packets
    // spanning multiple reads still go through the same reassembly path.
    function readInto(reader, n) {
        if (n >= 0 && n <= maxMessageSize && n <= _data.len() - _pos) {
            reader.data = _data
            reader.pos = _pos
            _pos += n
            reader.end = _pos
        } else {
            reader.data = read(n)
            reader.pos = 0
            reader.end = n
        }
    }

    function read(n) {
        if (n < 0 || n > maxMessageSize) throw "SQL: invalid message size"
        if (!n) return ""
        local parts = null
        while (true) {
            if (_pos == _data.len()) {
                // An empty GBytes may expose a null data pointer.
                local data = chunk(_ahead || n > 65536 ? 65536 : n)
                if (data == null || !data.len()) throw "SQL: unexpected end of stream"
                _data = data
                _pos = 0
            }
            local available = _data.len() - _pos
            if (n <= available) {
                _pos += n
                local last = _data.slice(_pos - n, _pos)
                return parts == null ? last : parts.append(last).join("")
            }
            if (parts == null) parts = []
            parts.append(_data.slice(_pos))
            _pos += available
            n -= available
        }
    }

    function write(bytes) {
        pending = true
        output.write_all(bytes, cancel)
        if (flushWrites) output.flush(cancel)
    }

    // Call only after the complete response, including any error, was consumed.
    function reject(state, code, message) {
        pending = false
        throw ServerError(state, code, message)
    }
}

local function result() {
    return {columns = [], rows = [], affectedRows = 0, insertId = null}
}

// Keep both columns of a join, even if their names collide.
local function addColumn(names, used, name) {
    local key = name
    if (name in used) {
        do { key = name + "_" + (++used[name]) } while (key in used)
    }
    used[key] <- 1
    names.append(key)
}

return {
    le = le, be = be, Reader = Reader, Stream = Stream, openSocket = openSocket,
    socketClient = socketClient, socketAddress = socketAddress,
    result = result, addColumn = addColumn, ServerError = ServerError,
    integerValue = integerValue, floatValue = floatValue
}
