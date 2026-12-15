local sql = import("../sqsql.nut")
local tasks = import("../sqsql/async.nut")
local wire = import("../sqsql/wire.nut")
local GLib = import("GLib")
local Gio = import("Gio")
local checkAsync = import("async-checks.nut")

checkAsync({driver = "sqlite"}, async function(fails) {
    // Reassemble a split length and a binary body on both runtime APIs.
    foreach (direct in [true, false]) {
        local parts = ["\0\0", "\0\x03" + "a\0", "\xff", ""]
        local pending = null
        local function nextPart() {
            if (pending != null) {
                assert(pending.left() == 2 && pending.data[pending.pos] == 0)
                pending = null
            }
            return parts.remove(0)
        }
        local io = {
            function get_input_stream() { return this }
            function get_output_stream() { return null }
            async function read_bytes_async(n, priority) {
                assert(!direct && n == 65536 && priority == 0)
                await sqgi.sleep(0)
                return GLib.Bytes.new(nextPart())
            }
        }
        if (direct) io.read_string_async <- async function(n) {
            assert(n == 65536)
            await sqgi.sleep(0)
            return nextPart()
        }
        local stream = tasks.Stream(io, {socket = null, cancellable = null})
        stream.buffer()
        await fails(tasks.connect(function() {
            assert(stream.read(4) == "\0\0\0\x03")
            assert(stream.read(3) == "a\0\xff")
            stream.read(1)
        }), "unexpected end of stream")
        assert(!parts.len())

        // Split the header and payload at each byte. The following incomplete
        // message must not replace the reader while the coroutine is suspended.
        local body = "a\0\xff", frame = "D\0\0\0\x07" + body
        for (local cut = 1; cut < frame.len(); ++cut) {
            parts = [frame.slice(0, cut), frame.slice(cut) + frame.slice(0, -1), ""]
            local reader = wire.Reader()
            await fails(tasks.connect(function() {
                assert(stream.readPostgresMessage(reader) == 'D')
                assert(reader.left() == body.len() && reader.byte() == 'a')
                pending = reader
                stream.readPostgresMessage(reader)
            }), "unexpected end of stream")
            assert(pending == null && !parts.len() && reader.take(reader.left()) == body.slice(1))
            reader.finish()
        }

        // Deliver a byte at a time, then reject a split length without
        // fetching a body or disturbing the previous binary result.
        foreach (length in ["\0\0\0\x03", "\x04\0\0\x05"]) {
            foreach (byte in frame + "D" + length) parts.append(byte.tochar())
            parts.append("unread")
            local reader = wire.Reader()
            await fails(tasks.connect(function() {
                assert(stream.readPostgresMessage(reader) == 'D')
                assert(reader.byte() == 'a')
                stream.readPostgresMessage(reader)
            }), "invalid message size")
            assert(parts.len() == 1 && parts.remove(0) == "unread")
            assert(reader.take(reader.left()) == body.slice(1))
            reader.finish()
        }
    }

    // Run the actual coroutine driver with a deterministic short writer.
    // The first unsent byte can be NUL. Never retry a hard error.
    foreach (mode in ["complete", "partial", "blocked", "error", "large", "buffered"]) {
        local data = mode == "large" ? array(32769, "x").join("") : "abc\0def"
        local attempts = 0, sent = "", writes = 0, flushes = 0
        local io = {
            function get_input_stream() { return null }
            function get_output_stream() { return this }
            function try_write(bytes, cancel) {
                ++attempts
                assert(cancel == null)
                if (mode == "error") throw "closed"
                local n = mode == "blocked" ? 0 : mode == "partial" ? 3 : bytes.len()
                sent += bytes.slice(0, n)
                return n
            }
            async function write_all_async(bytes, priority) {
                ++writes
                sent += bytes
                return bytes.len()
            }
            async function flush_async(priority) { ++flushes }
        }
        local stream = tasks.Stream(io, {socket = null, cancellable = null})
        stream.flushWrites = mode == "buffered"
        local task = tasks.connect(function() { stream.write(data); return io })
        if (mode == "error") await fails(task, "closed")
        else await task
        assert(sent == (mode == "error" ? "" : data))
        assert(attempts == (mode == "large" || mode == "buffered" ? 0 : 1))
        assert(writes == (mode == "complete" || mode == "error" ? 0 : 1))
        assert(flushes == (mode == "buffered" ? 1 : 0))
    }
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
