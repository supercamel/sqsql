// No database or network required. Supply recorded protocol shapes through Gio.
local sql = import("../sqsql.nut")
local auth = import("../sqsql/auth.nut")
local wire = import("../sqsql/wire.nut")
local GLib = import("GLib")
local Gio = import("Gio")

local function throws(fn, expected) {
    try { fn() }
    catch (e) {
        if (!e.tostring().contains(expected)) throw e
        return e
    }
    throw "expected failure containing " + expected
}

local function replay(bytes) {
    local input = Gio.MemoryInputStream.new_from_bytes(GLib.Bytes.new(bytes))
    local output = Gio.MemoryOutputStream.new_resizable()
    local io = Gio.SimpleIOStream.new(input, output)
    return {
        io = io,
        connect = function(driver, tls = false) {
            return sql.connectStream(io, {driver = driver, user = "user", password = "pencil",
                database = "test", tls = tls})
        },
        sent = function() {
            assert(io.is_closed())
            return output.steal_as_bytes().get_data()
        }
    }
}

// A protocol failure must neither return partial rows nor leave a reusable connection.
local function invalidReply(driver, login, reply, reason, params = []) {
    local peer = replay(login + reply)
    local db = peer.connect(driver)
    local e = throws(@() db.execute(params.len() ? "SELECT ?" : "SELECT 1", params), reason)
    assert(typeof e == "string" && e.starts_with("SQL: "))
    assert(db.isClosed() && peer.io.is_closed())
    throws(@() db.query("SELECT 2"), "closed")
    db.close()
}

local function checkCuts(driver, login, response, params = []) {
    // Include cuts inside packet headers, metadata, rows and the final acknowledgement.
    for (local i = 0; i < login.len(); i++) {
        local peer = replay(login.slice(0, i))
        throws(@() peer.connect(driver), "unexpected end of stream")
        assert(peer.io.is_closed())
    }
    for (local i = 0; i < response.len(); i++)
        invalidReply(driver, login, response.slice(0, i), "unexpected end of stream", params)
}

// Skipped fields obey the same packet boundary as returned fields.
local cursor = wire.Reader("a\0b")
cursor.skip(0)
assert(cursor.take(1) == "a")
foreach (size in [-1, 3, 9223372036854775807]) {
    throws(@() cursor.skip(size), "truncated field")
    assert(cursor.left() == 2)
}
cursor.skip(1)
assert(cursor.byte() == 'b')
cursor.skip(0)
cursor.finish()
throws(@() cursor.skip(1), "truncated field")

// RFC 7677 section 3, including mutual authentication.
local scram = auth.Scram("user", "rOprNGfwEbeRWgbNEkqO")
local serverNonce = "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0"
local challenge = serverNonce + ",s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"
assert(scram.respond("pencil", challenge) == "c=biws," + serverNonce +
    ",p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=")
local verifier = "v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4="
scram.verify(verifier)
throws(@() scram.verify(verifier.replace("6", "7")), "signature")
throws(@() scram.respond("pencil", challenge.replace("rOpr", "nope")), "challenge")
throws(@() scram.respond("pencil", challenge.replace("4096", "999999")), "iteration")
local nonce = auth.nonce()
assert(nonce.len() == 24 && nonce != auth.nonce())
assert(auth.postgresMD5("sqsql", "pencil", "abcd") == "md5e74541f13f12499f74b1c26aa815a97c")
print("Authentication passed\n")

local function pg(tag, data) {
    local n = data.len() + 4
    return tag + "\0\0" + (n >> 8).tochar() + (n & 255).tochar() + data
}

local function pgColumn(name, oid) {
    return name + "\0\0\0\0\0\0\0\0\0" + (oid >> 8).tochar() + (oid & 255).tochar() +
        "\xff\xff\xff\xff\xff\xff\0\0"
}

local ready = pg("Z", "I")
local pgLogin = pg("R", "\0\0\0\0") + pg("S", "client_encoding\0UTF8\0") + ready
// A caller's output stream can buffer even a non-TLS login. The startup
// message must reach the peer before the first response is read.
local sink = Gio.MemoryOutputStream.new_resizable()
local buffered = Gio.BufferedOutputStream.new_sized(sink, 4096)
local startup = Gio.MemoryInputStream.new_from_bytes(GLib.Bytes.new(pgLogin))
local session = sql.connectStream(Gio.SimpleIOStream.new(startup, buffered),
    {driver = "postgres", user = "u", tls = false})
assert(sink.get_data_size() > 0)
session.close()

// Before a TLS upgrade, even a one-byte read must leave the rest for Gio.
// Then split fields across the read-ahead boundary, including binary data.
local payload = array(65535, "a").join("") + "\0\xff" + array(65536, "b").join("") + "end"
local source = Gio.MemoryInputStream.new_from_bytes(GLib.Bytes.new("S" + payload))
local stream = wire.Stream(Gio.SimpleIOStream.new(source, Gio.MemoryOutputStream.new_resizable()),
    {socket = null, cancellable = null})
assert(stream.read(1) == "S" && source.tell() == 1)
stream.buffer()
assert(stream.read(65535) == payload.slice(0, 65535))
assert(stream.read(0) == "" && stream.read(65538) == payload.slice(65535, -3))
assert(stream.read(3) == "end")
throws(@() stream.read(1), "unexpected end of stream")
stream.close()

// A packet at a nonzero offset can share a buffer with the next packet.
// The next packet begins with a NUL which must not terminate this one.
local peerBuffer = replay("!abc\0xy\0" + payload)
local packets = wire.Stream(peerBuffer.io, {socket = null, cancellable = null})
packets.buffer()
local packet = wire.Reader()
assert(packets.read(1) == "!")
packets.readInto(packet, 3)
throws(@() packet.cstring(), "missing string terminator")
// Reject even integral floats. A fractional field width used to leave a
// fractional offset or consume one more byte than the caller requested.
foreach (width in [1.5, 0.0, 1.0, null, false, "1"]) {
    local start = packet.pos
    throws(@() packet.skip(width), "invalid field width")
    throws(@() packet.take(width), "invalid field width")
    throws(@() packet.big(width), "invalid field width")
    throws(@() packet.little(width), "invalid field width")
    assert(typeof packet.pos == "integer" && packet.pos == start && packet.left() == 3)
}
foreach (width in [-1, 4, 9223372036854775807]) {
    throws(@() packet.take(width), "truncated field")
    throws(@() packet.big(width), "truncated integer")
    throws(@() packet.little(width), "truncated integer")
}
assert(packet.left() == 3 && packet.take(3) == "abc")
packet.finish()
throws(@() packet.byte(), "missing byte")
packets.readInto(packet, 0)
packet.finish()
throws(@() packet.cstring(), "missing string terminator")
packets.readInto(packet, 4)
assert(packet.cstring() == "" && packet.cstring() == "xy")
packet.finish()
// Reusing the reader for a fragmented packet must reset both bounds.
packets.readInto(packet, payload.len() - 3)
assert(packet.take(packet.left()) == payload.slice(0, -3))
packet.finish()
packets.readInto(packet, 3)
assert(packet.take(3) == "end")
packet.finish()
packets.close()

// Put the 64 KiB read boundary at every position in three consecutive
// messages, including the empty body, length bytes and binary payload.
local binary = "\0\xffx\0", frames = pg("1", "") + pg("D", binary) + ready
for (local cut = 0; cut <= frames.len(); ++cut) {
    local prefix = 65536 - cut
    local peer = replay(payload.slice(0, prefix) + frames)
    local channel = wire.Stream(peer.io, {socket = null, cancellable = null})
    channel.buffer()
    channel.read(prefix)
    assert(channel.readPostgresMessage(packet) == '1')
    packet.finish()
    throws(@() packet.byte(), "missing byte")
    assert(channel.readPostgresMessage(packet) == 'D')
    assert(packet.take(packet.left()) == binary)
    packet.finish()
    assert(channel.readPostgresMessage(packet) == 'Z' && packet.byte() == 'I')
    packet.finish()
    channel.close()
}

// A 65,537-byte body needs more than 16 length bits and crosses a buffer
// boundary. Preserve the trailing NUL and 0xff without taking the next tag.
local largeBody = payload.slice(0, 65537)
local largeFrames = wire.Stream(replay("D\0\x01\0\x05" + largeBody + ready).io,
    {socket = null, cancellable = null})
largeFrames.buffer()
assert(largeFrames.readPostgresMessage(packet) == 'D')
assert(packet.take(packet.left()) == largeBody)
packet.finish()
assert(largeFrames.readPostgresMessage(packet) == 'Z' && packet.byte() == 'I')
packet.finish()
largeFrames.close()

// Reject an invalid length before consuming a buffered header. The reader
// must keep its previous bounds and contents, including on a short body.
local maxBody = 64 * 1024 * 1024
local function checkBadFrame(size, prefetched) {
    local header = "D" + wire.be(size, 4)
    local peer = replay(prefetched ? pg("D", binary) + header : header)
    local channel = wire.Stream(peer.io, {socket = null, cancellable = null})
    channel.buffer()
    local reader = wire.Reader(binary)
    if (prefetched) assert(channel.readPostgresMessage(reader) == 'D')
    assert(reader.byte() == 0)
    local data = reader.data, pos = reader.pos, end = reader.end
    // Exactly the limit is a valid declaration. No body bytes were supplied.
    local reason = size == maxBody + 4 ? "unexpected end of stream" : "invalid message size"
    throws(@() channel.readPostgresMessage(reader), reason)
    assert(reader.data == data && reader.pos == pos && reader.end == end)
    assert(reader.take(reader.left()) == binary.slice(1))
    if (size != maxBody + 4) assert(channel.read(5) == header)
    channel.close()
}
foreach (size in [0, 1, 2, 3, maxBody + 4, maxBody + 5, 0x80000000, 0xffffffff]) {
    checkBadFrame(size, false)
    checkBadFrame(size, true)
}

// A faulty transport must not supply extra bytes before the TLS switch.
local Overread = class extends wire.Stream {
    constructor() {}
    function chunk(n) {
        assert(n == 1)
        return "S!"
    }
}
local exact = Overread()
throws(@() exact.read(1), "oversized stream read")
assert(exact._data == "" && exact._pos == 0)

// A fractional byte count must never turn the next packet offset into a float.
local counted = wire.Stream(replay("!abc").io, {socket = null, cancellable = null})
counted.buffer()
assert(counted.read(1) == "!")
foreach (n in [null, false, "1", 0.5, 1.0, -1, maxBody + 1, 9223372036854775807]) {
    throws(@() counted.readInto(packet, n), "invalid message size")
    throws(@() counted.read(n), "invalid message size")
    packet.finish()
}
assert(counted.read(3) == "abc")
counted.close()

local pgStart = pg("1", "") + pg("2", "")
local pgFields = pg("T", "\0\x04" + pgColumn("n", 20) + pgColumn("n", 16) +
    pgColumn("amount", 1700) + pgColumn("missing", 25))
local pgRows = pgStart + pgFields + pg("D", "\0\x04\0\0\0\x02" + "42" + "\0\0\0\x01t" +
    "\0\0\0\x04" + "1.00" + "\xff\xff\xff\xff") + pg("C", "SELECT 1\0") + ready
local pgError = pg("E", "SERROR\0C23505\0Mduplicate\0\0")
local begin = pgStart + pg("n", "") + pg("C", "BEGIN\0") + pg("Z", "T")
local rollback = pgStart + pg("n", "") + pg("C", "ROLLBACK\0") + ready
local commit = pgStart + pg("n", "") + pg("C", "COMMIT\0") + ready

local pgPeer = replay(pgLogin + pgRows + pgError + ready + pgRows +
    begin + rollback + begin + commit + begin + pgError + pg("Z", "E") + rollback +
    pgStart + pgFields + pg("C", "SELECT 0\0") + ready)
local db = pgPeer.connect("postgresql")
local text = "O'Brien $1 ?"
local result = db.execute("SELECT $1, $2, $3, $4", [text, 1.25, false, null])
local row = result.rows[0]
assert(result.columns.join(",") == "n,n_2,amount,missing")
assert(row.n == 42 && row.n_2 == true && row.amount == "1.00" && row.missing == null)
throws(@() db.query("SELECT $1", ["\0"]), "NUL")
throws(@() db.query("SELECT $1", [{}]), "parameter type")
local err = throws(@() db.query("bad"), "duplicate")
assert(err.sqlstate == "23505" && err.code == null && !db.isClosed())
assert(db.scalar("SELECT 42") == 42)
throws(@() db.transaction(function(tx) { throw "user error" }), "user error")
assert(db.transaction(@(tx) 37) == 37)
throws(@() db.transaction(function(tx) {
    try { tx.query("bad") } catch (_) {}
}), "aborted")
assert(db.one("SELECT 1 WHERE false") == null)
db.close()
db.close()
throws(@() db.query("SELECT 1"), "closed")
local sent = pgPeer.sent()
assert(sent.contains("\0SELECT $1, $2, $3, $4\0\0\0"))
assert(sent.contains(text + "\0\0\0\x04" + "1.25" + "\0\0\0\x01" + "f\xff\xff\xff\xff"))
assert(sent.split("\0ROLLBACK\0").len() == 3 && sent.split("\0COMMIT\0").len() == 2)
assert(sent.ends_with("X\0\0\0\x04"))
// Describe, Execute and Sync must appear once for every Parse/Bind pair.
local trailer = pg("D", "P\0") + pg("E", "\0\0\0\0\0") + pg("S", "")
assert(sent.split(trailer).len() > 2)
assert(sent.split(trailer).len() == sent.split(pg("S", "")).len())
local refusal = replay("N")
throws(@() refusal.connect("postgres", true), "refused TLS")
assert(refusal.sent() == "\0\0\0\x08\x04\xd2\x16\x2f")
local insecure = replay(pg("R", "\0\0\0\x03"))
throws(@() insecure.connect("postgres"), "unsafe")
assert(!insecure.sent().contains("pencil"))
checkCuts("postgres", pgLogin, pgRows)
local boolFields = pgStart + pg("T", "\0\x01" + pgColumn("flag", 16))
local done = pg("C", "SELECT 1\0") + ready
local function pgValue(oid, text) {
    return pgStart + pg("T", "\0\x01" + pgColumn("v", oid)) +
        pg("D", "\0\x01\0\0\0" + text.len().tochar() + text) + done
}
local numbers = replay(pgLogin + pgValue(16, "f") + pgValue(701, "-1.25e-20") +
    pgValue(701, "Infinity") + pgValue(1700, "12345678901234567890.1234567890"))
db = numbers.connect("postgres")
assert(db.scalar("SELECT false") == false)
assert(db.scalar("SELECT -1.25e-20") == -1.25e-20)
assert(db.scalar("SELECT 'Infinity'::float8") == "Infinity")
assert(db.scalar("SELECT 12345678901234567890.1234567890") == "12345678901234567890.1234567890")
db.close()
foreach (test in [
    ["D\0\0\0\0", "invalid message size"],
    ["D\0\0\0\x03", "invalid message size"],
    ["D\x04\0\0\x05", "invalid message size"],
    ["D\x80\0\0\0", "invalid message size"],
    ["D\xff\xff\xff\xff", "invalid message size"],
    [pg("T", "\0\x01n\0" + array(5, "x").join("")), "truncated field"],
    [pg("T", "\0\x01" + pgColumn("n", 20).slice(0, -1)), "truncated field"],
    [pgFields + pg("D", "\0\x03"), "row width"],
    [boolFields + pg("D", "\0\x01\0\0\0\x02t"), "truncated field"],
    [boolFields + pg("D", "\0\x01\0\0\0\x01t!"), "trailing bytes"],
    [boolFields + pg("D", "\0\x01\0\0\0\x01x") + done, "boolean"],
    [pgValue(20, "12x"), "invalid integer"],
    [pgValue(20, "-9223372036854775809"), "invalid integer"],
    [pgValue(20, "12\0x"), "invalid integer"],
    [pgValue(701, "1.2.3"), "invalid float"],
    [pgValue(701, "1e9999"), "invalid float"],
    [pgStart + pg("C", "SELECT 1") + ready, "missing string terminator"],
    [pgStart + pg("n", "") + ready, "incomplete"],
    [pgRows.slice(0, -ready.len()) + pg("Z", "I!"), "trailing bytes"],
    [pgError, "unexpected end of stream"],
    [pgError + pg("Z", "?"), "transaction status"]
]) invalidReply("postgres", pgLogin, test[0], test[1])

// Failure of ROLLBACK must not hide what the caller threw.
local brokenRollback = replay(pgLogin + begin + pgError + ready)
db = brokenRollback.connect("postgres")
local original = {reason = "callback failed"}
try {
    db.transaction(function(tx) { throw original })
    throw "transaction swallowed callback failure"
} catch (e) { assert(e == original) }
assert(db.isClosed() && brokenRollback.io.is_closed())
assert(brokenRollback.sent().contains("\0ROLLBACK\0"))
print("PostgreSQL passed\n")

local function packet(sequence, data) {
    local n = data.len()
    return (n & 255).tochar() + (n >> 8).tochar() + "\0" + sequence.tochar() + data
}

local function greeting(plugin) {
    return packet(0, "\x0a" + "8.4.0\0\x01\0\0\0" + "01234567" +
        "\0\xff\xf7\x2d\x02\0\xff\xff\x15\0\0\0\0\0\0\0\0\0\0" + "890123456789\0" + plugin + "\0")
}

local function column(seq, name, kind, flags = 0, scale = 0) {
    return packet(seq, "\x03" + "def\0\0\0" + name.len().tochar() + name +
        "\0\x0c\x2d\0\xff\0\0\0" + kind.tochar() + flags.tochar() + "\0" + scale.tochar() + "\0\0")
}

local ok = "\0\0\0\x02\0\0\0", eof = "\xfe\0\0\x02\0"
local mysqlLogin = greeting("mysql_native_password") + packet(2, ok)
local textRows = packet(1, "\x03") + column(2, "id", 8, 32) + column(3, "id", 253) +
    column(4, "note", 253) + packet(5, eof) +
    packet(6, "\x14" + "18446744073709551615" + "\x03" + "A\0B\xfb") +
    packet(7, "\x01" + "5\0\x03" + "abc") + packet(8, eof)
local prepared = packet(1, "\0\x2a\0\0\0\x01\0\x01\0\0\0\0") +
    column(2, "?", 253) + packet(3, eof) + column(4, "x", 253) + packet(5, eof)
local binaryRows = packet(1, "\x07") + column(2, "n", 3) + column(3, "d", 5) +
    column(4, "s", 253) + column(5, "day", 10) + column(6, "t", 11, 0, 3) +
    column(7, "amount", 246) + column(8, "missing", 253) + packet(9, eof) +
    packet(10, "\0\0\x01\xfe\xff\xff\xff\0\0\0\0\0\0\x11\x40\x03" + "a\0b" +
        "\x04\xe8\x07\x02\x1d\x0c\x01\x01\0\0\0\x02\x03\x04\x40\xe2\x01\0\x04" + "1.20") +
    packet(11, eof)
local mysqlError = packet(1, "\xff\x26\x04#23000duplicate")
local mysqlPeer = replay(mysqlLogin + textRows + prepared + binaryRows + prepared + mysqlError +
    prepared + packet(1, "\0\x02\x07\x02\0\0\0") + packet(1, ok) + packet(1, ok))
db = mysqlPeer.connect("mariadb")
local rows = db.query("SELECT id, id, note")
assert(rows.len() == 2 && rows[0].id == "18446744073709551615")
assert(rows[0].id_2 == "A\0B" && rows[0].note == null && rows[1].id == 5 && rows[1].id_2 == "")
row = db.one("SELECT ?", [text])
assert(row.n == -2 && row.d == 4.25 && row.s == "a\0b" && row.day == "2024-02-29")
assert(row.t == "-26:03:04.123" && row.amount == "1.20" && row.missing == null)
err = throws(@() db.execute("INSERT INTO t VALUES (?)", [1]), "duplicate")
assert(err.code == 1062 && err.sqlstate == "23000" && !db.isClosed())
throws(@() db.query("SELECT ?", [1, 2]), "expected 1")
result = db.execute("INSERT INTO t VALUES (1), (2)")
assert(result.affectedRows == 2 && result.insertId == 7)
throws(@() db.transaction(@(tx) tx.transaction(@(nested) null)), "nested")
db.close()
sent = mysqlPeer.sent()
assert(sent.contains(GLib.base64_decode("YKlv6+nmZA7hHLKK2VYOqJ3/1l0=")))
assert(sent.contains("\x16" + "SELECT ?") && sent.contains("\xfd\0" + text.len().tochar() + text))
assert(sent.split("\x19\x2a\0\0\0").len() == 4)
assert(sent.contains("\x03ROLLBACK"))
local sha = greeting("caching_sha2_password")
local cached = replay(sha + packet(2, "\x01\x03") + packet(3, ok))
cached.connect("mysql").close()
assert(cached.sent().contains(GLib.base64_decode("u1jd8y2g3kiWfttvsyfdBGQKJRCcfWll4D3zAJJjU2o=")))
local full = replay(sha + packet(2, "\x01\x04"))
throws(@() full.connect("mysql"), "requires TLS")
assert(!full.sent().contains("pencil"))
checkCuts("mysql", mysqlLogin, textRows)
checkCuts("mariadb", mysqlLogin, prepared + binaryRows, [1])
local fields = packet(1, "\x01") + column(2, "s", 253) + packet(3, eof)
local function mysqlValue(kind, text, flags = 0) {
    return packet(1, "\x01") + column(2, "v", kind, flags) + packet(3, eof) +
        packet(4, text.len().tochar() + text) + packet(5, eof)
}
local zeros = replay(mysqlLogin + mysqlValue(3, "0000000042") + mysqlValue(8, "9223372036854775808", 32))
db = zeros.connect("mysql")
assert(db.scalar("SELECT 42") == 42)
assert(db.scalar("SELECT 9223372036854775808") == "9223372036854775808")
db.close()
foreach (test in [
    [packet(2, ok), "sequence"],
    [packet(1, "\x01") + packet(2, "\xfc\x03\0ab"), "truncated field"],
    [packet(1, "\x01") + packet(2, "\0\0\0\0\x01n\x02x"), "truncated field"],
    [packet(1, "\x01") + packet(2, "\0\0\0\0\x01n\0\x0c" + "12345"), "truncated field"],
    ["\0\0\0\x01", "invalid or oversized"],
    ["\xff\xff\xff\x01", "invalid or oversized"],
    [packet(1, "\xfbignored"), "LOCAL INFILE"],
    [packet(1, "\0\0\0\x0a\0\0\0"), "multiple MySQL results"],
    [fields + packet(4, "\xfd\x01"), "truncated integer"],
    [fields + packet(4, "\x02x"), "truncated field"],
    [fields + packet(4, "\x01xy"), "trailing bytes"],
    [mysqlValue(8, "9223372036854775808"), "invalid integer"],
    [mysqlValue(8, "18446744073709551616", 32), "invalid integer"],
    [mysqlValue(3, "42.7"), "invalid integer"],
    [mysqlValue(5, "3.14\0x"), "invalid float"],
    [packet(1, "\0\0\0\x02\0"), "truncated"],
    [packet(1, "\0\xfb\0\x02\0\0\0"), "invalid MySQL OK"]
]) invalidReply("mysql", mysqlLogin, test[0], test[1])
local shortLogin = replay(greeting("mysql_native_password") + packet(2, "\0"))
throws(@() shortLogin.connect("mysql"), "missing byte")
assert(shortLogin.io.is_closed())
local switchAuth = replay(sha + packet(2, "\xfemysql_native_password\0" + "01234567890123456789\0") +
    packet(4, ok))
switchAuth.connect("mysql").close()
assert(switchAuth.sent().contains(GLib.base64_decode("YKlv6+nmZA7hHLKK2VYOqJ3/1l0=")))

local many = packet(1, "\0\x2a\0\0\0\0\0\x05\0\0\0\0")
for (local i = 0; i < 5; i++) many += column(i+2, "?", 253)
local bindPeer = replay(mysqlLogin + many + packet(7, eof) + packet(1, ok))
db = bindPeer.connect("mysql")
db.execute("INSERT INTO t VALUES (?, ?, ?, ?, ?)", [-2, 4.25, "a\0b", true, null])
db.close()
assert(bindPeer.sent().contains("\x10\x01\x08\0\x05\0\xfd\0\x01\0\x06\0" +
    "\xfe\xff\xff\xff\xff\xff\xff\xff\0\0\0\0\0\0\x11\x40\x03" + "a\0b\x01"))
print("MySQL and MariaDB passed\n")

// Exercise a real local socket. Only the Unix socket allows full authentication here.
local MySQL = import("../sqsql/mysql.nut")
local windows = import("system").os.name == "windows"
local listener = Gio.SocketListener.new()
local opt = {socket = null, timeout = 2, user = "user", password = "pencil",
    tls = false, database = "test", cancellable = null}
if (windows) {
    opt.host <- "127.0.0.1"
    local address = Gio.InetSocketAddress.new(Gio.InetAddress.new_from_string(opt.host), 0)
    local bound = listener.add_address(address, Gio.SocketType.stream, Gio.SocketProtocol.tcp, null)
    opt.port <- bound.get_port()
} else {
    opt.socket = GLib.get_tmp_dir() + "/sqsql-" + GLib.uuid_string_random()
    local address = Gio.UnixSocketAddress.new(opt.socket)
    listener.add_address(address, Gio.SocketType.stream, Gio.SocketProtocol["default"], null)
}
local client = wire.openSocket(opt)
local server = listener.accept(null)[0]
listener.close()
if (!windows) GLib.unlink(opt.socket)
server.get_socket().set_timeout(2)
local login = windows ? mysqlLogin : sha + packet(2, "\x01\x04") + packet(4, ok)
server.get_output_stream().write_all(login + textRows, null)
local driver = MySQL(wire.Stream(client, opt))
driver.login(opt)
assert(driver.execute("SELECT id, id, note", []).rows[1].note == "abc")
driver.quit()
client.close(null)
local request = []
while (true) {
    local bytes = server.get_input_stream().read_bytes(1024, null).get_data()
    if (!bytes.len()) break
    request.append(bytes)
}
server.close(null)
assert(request.join("").contains("\x07\0\0\x03pencil\0") == !windows)
print(windows ? "TCP socket passed\n" : "Unix socket passed\n")

throws(@() sql.connect({driver="unknown"}), "driver")
throws(@() sql.connect({driver="mysql", user="a\0b"}), "invalid user")
throws(@() sql.connect({driver="postgres", user="u", port=0}), "invalid port")
throws(@() sql.connect({driver="mysql", user="u", tls="yes"}), "boolean")
throws(@() sql.connect({driver="postgres", user="u", typo=1}), "unknown option")
throws(@() sql.connect({driver="mysql", user="u", port=65536}), "invalid port")
throws(@() sql.connect({driver="postgres", user="u", timeout=-1}), "timeout")
throws(@() sql.connect({driver="mysql", user="u", tls=false, tlsCAFile="ca.pem"}), "tlsCAFile")

// Local validation must leave the next response untouched, with no writes.
local untouched = replay(mysqlLogin + packet(1, ok))
db = untouched.connect("mysql")
throws(@() db.query("bad\0sql"), "invalid statement")
throws(@() db.query("bad", {}), "parameters")
throws(@() db.query("bad", array(65536, null)), "parameters")
throws(@() db.query("bad", [1, []]), "index 1")
assert(!db.isClosed())
db.execute("DO 1")
db.close()
local writes = untouched.sent()
assert(!writes.contains("bad") && writes.ends_with("\x03DO 1\x01\0\0\0\x01"))
print("Connection validation passed\n")
