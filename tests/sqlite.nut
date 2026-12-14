local sql = import("../sqsql.nut")
local checkShared = import("values.nut")
local GLib = import("GLib")
local Gio = import("Gio")

local function fails(fn, expected) {
    try { fn() }
    catch (e) {
        if (typeof expected == "integer") {
            if (typeof e != "instance" || e.code != expected || e.sqlstate != null) throw e
        } else if (!e.tostring().contains(expected)) throw e
        return
    }
    throw "Expected SQLite failure " + expected
}

local db = sql.connect({driver = "sqlite"})
print("SQLite " + db.scalar("SELECT sqlite_version()") + "\n")
checkShared(db, "sqlite")
db.execute("CREATE TABLE item(id INTEGER PRIMARY KEY, label TEXT UNIQUE, qty INTEGER, cost REAL, note)")
local insert = "INSERT INTO item(label, qty, cost, note) VALUES (?, ?, ?, ?) RETURNING id"
local label = "O'Brien ? 🐿\0end"
local args = [label, 9223372036854775807, 1.25, null]
local added = db.execute(insert, args)
assert(added.affectedRows == 1 && added.rows[0].id == 1)
local result = db.execute("SELECT * FROM item WHERE label = ?", [label])
assert(result.affectedRows == 0 && result.columns.join(",") == "id,label,qty,cost,note")
local row = result.rows[0]
assert(row.label == label && row.qty == args[1] && row.cost == 1.25 && row.note == null)
assert(db.scalar("SELECT ? AND NOT ?", [true, false]) == 1)
assert(db.scalar("SELECT ?", [""]) == "")
assert(db.scalar("SELECT x'00ff6100'") == "\0\xff" + "a\0")
assert(db.scalar("SELECT zeroblob(0)") == "")
assert(db.one("SELECT id, id FROM item").id_2 == 1)
assert(db.one("SELECT 1 WHERE 0") == null)
assert(db.execute("SELECT label FROM item WHERE 0").columns[0] == "label")

fails(@() db.query("SELECT ?"), "expected 1")
fails(@() db.query("SELECT 1", [123]), "expected 0")
fails(@() db.execute("DELETE FROM item; SELECT 1"), "one SQLite statement")
fails(@() db.query(" -- nothing"), "empty SQLite statement")
fails(@() db.query("SELECT missing FROM item"), 1)
fails(@() db.transaction(function(tx) {
    tx.execute("UPDATE item SET qty = 0")
    tx.execute(insert, args)
}), 19)
assert(db.scalar("SELECT qty FROM item") == args[1])
fails(@() db.transaction(function(tx) {
    try { tx.execute("INSERT OR ROLLBACK INTO item(label) VALUES (?)", [label]) }
    catch (_) {}
    tx.execute("DELETE FROM item")
}), "transaction aborted")
assert(db.scalar("SELECT count(*) FROM item") == 1)
fails(@() db.transaction(function(tx) {
    tx.execute("UPDATE item SET qty = 1")
    throw "user rollback"
}), "user rollback")
assert(db.scalar("SELECT qty FROM item") == args[1])
local changes = db.transaction(function(tx) {
    return tx.execute("UPDATE item SET qty = ?", [-3]).affectedRows
})
assert(changes == 1 && db.scalar("SELECT qty FROM item") == -3)
assert(db.execute("UPDATE item SET qty = 0 WHERE 0").affectedRows == 0)
assert(db.execute("DELETE FROM item").affectedRows == 1)

// The constraint is checked by COMMIT, after a successful callback.
db.execute("PRAGMA foreign_keys = ON")
db.execute("CREATE TABLE child(parent INTEGER REFERENCES item(id) DEFERRABLE INITIALLY DEFERRED)")
local callbackFinished = false
fails(@() db.transaction(function(tx) {
    tx.execute("INSERT INTO child VALUES (42)")
    callbackFinished = true
}), 19)
assert(callbackFinished && db.scalar("SELECT count(*) FROM child") == 0)
db.transaction(function(tx) {
    tx.execute("INSERT INTO child VALUES (42)")
    tx.execute("INSERT INTO item(id) VALUES (42)")
})
assert(db.scalar("SELECT count(*) FROM child") == 1)
db.close()
db.close()
fails(@() db.query("SELECT 1"), "closed")
fails(@() sql.connect({driver="sqlite", host="localhost"}), "option")
fails(@() sql.connectStream(null, {driver="sqlite"}), "network stream")

// Reopening and deleting the file also checks statement and handle cleanup on Windows.
local folder = GLib.dir_make_tmp("sqsql-test-XXXXXX")
local file = Gio.File.new_for_path(folder).get_child("sqsql café.db")
local opt = {driver="sqlite", database=file.get_path(), timeout=0}
local closed
try {
    sql.withConnection(opt, function(first) {
        closed = first
        first.execute("CREATE TABLE data(v TEXT)")
        first.execute("INSERT INTO data VALUES (?)", [label])
        // timeout=0 makes contention deterministic, without sleeps or threads.
        sql.withConnection(opt, function(second) {
            first.transaction(function(tx) {
                tx.execute("UPDATE data SET v = 'uncommitted'")
                assert(second.scalar("SELECT v FROM data") == label)
                fails(@() second.execute("UPDATE data SET v = 'blocked'"), 5) // SQLITE_BUSY
            })
            assert(second.scalar("SELECT v FROM data") == "uncommitted")
            assert(second.execute("UPDATE data SET v = ?", [label]).affectedRows == 1)
        })
    })
    assert(closed.isClosed())
    sql.withConnection(opt, function(second) {
        assert(second.scalar("SELECT v FROM data") == label)
    })
    local sentinel = {message = "stop"}
    local caught = null
    try {
        sql.withConnection(opt, function(conn) {
            closed = conn
            conn.transaction(function(tx) {
                tx.execute("DELETE FROM data")
                throw sentinel
            })
        })
    } catch (e) { caught = e }
    assert(caught == sentinel && closed.isClosed())
    assert(sql.withConnection(opt, @(conn) conn.scalar("SELECT v FROM data")) == label)
} catch (e) {
    GLib.unlink(opt.database)
    GLib.rmdir(folder)
    throw e
}
assert(GLib.unlink(opt.database) == 0)
assert(GLib.rmdir(folder) == 0)
print("SQLite memory and file tests passed\n")
