// Run from the project root after bash test-databases.sh up.
local sql = import("../sqsql.nut")
local checkShared = import("values.nut")
local checkAsync = import("async-checks.nut")
local Gio = import("Gio")
local caFile = import("GLib").getenv("SQSQL_TEST_CA")
local ports = {mysql = 13306, mariadb = 13307, postgres = 15432}

local function checkValues(db, pg) {
    // Cross the MySQL length-prefix boundaries and Gio's 64 KiB read buffer.
    local echo = pg ? "SELECT $1::text" : "SELECT ?"
    foreach (n in [250, 251, 65535, 65536]) {
        local text = array(n, "a").join("")
        assert(db.scalar(echo, [text]) == text)
    }
    local row = db.one("SELECT CAST('123456789012345.1234' AS DECIMAL(19,4)) AS amount, " +
        "CAST('2024-02-29' AS DATE) AS dayval, CAST('12:44:59.012345' AS TIME(6)) AS timeval, " +
        (pg ? "$1::bigint" : "CAST(? AS SIGNED)") + " AS big", [9223372036854775807])
    assert(row.amount == "123456789012345.1234" && row.big == 9223372036854775807)
    assert(row.dayval == "2024-02-29" && row.timeval == "12:44:59.012345")

    if (!pg) {
        assert(db.scalar(echo, ["a\0b"]) == "a\0b")
        local maximum = "18446744073709551615"
        db.execute("CREATE TEMPORARY TABLE sqsql_unsigned (n BIGINT UNSIGNED)")
        db.execute("INSERT INTO sqsql_unsigned VALUES (?)", [maximum])
        // Exercise both the text and prepared-statement result formats.
        assert(db.scalar("SELECT n FROM sqsql_unsigned") == maximum)
        assert(db.scalar("SELECT n FROM sqsql_unsigned WHERE n > ?", [0]) == maximum)
    }
}

local function checkRecovery(db, pg) {
    local failure = null
    try {
        db.query("SELECT missing_column FROM sqsql_items WHERE id = " + (pg ? "$1" : "?"), [1])
    } catch (e) { failure = e }
    assert(failure != null && failure.sqlstate == (pg ? "42703" : "42S22"))
    // More than 256 packets wraps the MySQL sequence number.
    local rows = db.query("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM r WHERE n<600) " +
        "SELECT n, repeat('z', 256) AS payload FROM r ORDER BY n")
    assert(rows.len() == 600 && rows[0].n == 1 && rows[599].n == 600)
    assert(rows[599].payload.len() == 256)
}

local function checkDefaultTrust(opt) {
    local untrusted = clone opt
    if ("tlsCAFile" in untrusted) delete untrusted.tlsCAFile
    local rejected = false
    try { sql.connect(untrusted).close() }
    catch (e) {
        if (!(e instanceof sqgi.GError) || e.domain != "g-tls-error-quark" ||
            e.code != Gio.TlsError.bad_certificate) throw e
        rejected = true
    }
    assert(rejected, "expected the default trust store to reject the private CA")
}

local function exercise(driver) {
    local pg = driver == "postgres"
    local opt = {driver = driver, user = "sqsql", password = "sqsql_test", database = "sqsql"}
    if (caFile != null) {
        opt.host <- "127.0.0.1"
        opt.port <- ports[driver]
        // These fixtures have a private CA. Default trust must reject them.
        checkDefaultTrust(opt)
        opt.tlsCAFile <- caFile
    } else {
        opt.socket <- ".sqsql-test/" + driver + (pg ? "/.s.PGSQL.5432" : "/mysqld.sock")
    }
    local insert = "INSERT INTO sqsql_items (label, qty, price, note) VALUES " +
        (pg ? "($1, $2, $3, $4)" : "(?, ?, ?, ?)")
    local select = "SELECT id, label, qty, price, note FROM sqsql_items WHERE label = " + (pg ? "$1" : "?")
    local label = "Café 🐿 ' ? $1 \\ \n"
    local closed
    sql.withConnection(opt, function(db) {
        closed = db
        print(driver + " " + db.scalar("SELECT version()") + "\n")
        checkShared(db, driver)
        checkValues(db, pg)
        db.execute("CREATE TEMPORARY TABLE sqsql_items (id " +
            (pg ? "BIGSERIAL" : "BIGINT AUTO_INCREMENT") + " PRIMARY KEY, " +
            "label VARCHAR(100) NOT NULL UNIQUE, qty BIGINT, price DOUBLE PRECISION, note VARCHAR(100))" +
            (pg ? "" : " DEFAULT CHARACTER SET utf8mb4"))
        local result = db.execute(insert, [label, -12345678901, 4.25, null])
        assert(result.affectedRows == 1)
        if (!pg) assert(result.insertId == 1)

        local row = db.one(select, [label])
        assert(row.id == 1 && row.label == label && row.qty == -12345678901)
        assert(row.price == 4.25 && row.note == null)
        assert(db.one(select, ["missing"]) == null)
        assert(db.scalar("SELECT qty FROM sqsql_items") == -12345678901)
        assert(db.scalar(pg ? "SELECT $1::boolean" : "SELECT CAST(? AS SIGNED)", [true]) == (pg ? true : 1))
        assert(db.scalar(pg ? "SELECT $1::text" : "SELECT ?", [""]) == "")

        local ok = db.transaction(function(tx) {
            local change = tx.execute("UPDATE sqsql_items SET qty = " + (pg ? "$1" : "?"), [41])
            return change.affectedRows
        })
        assert(ok == 1 && db.scalar("SELECT qty FROM sqsql_items") == 41)
        local duplicate = null
        try {
            db.transaction(function(tx) {
                tx.execute(insert, ["second", 1, 0.0, ""])
                tx.execute(insert, [label, 2, 1.0, "duplicate"])
            })
        } catch (e) { duplicate = e }
        assert(duplicate != null && duplicate.sqlstate == (pg ? "23505" : "23000"))
        assert(db.scalar("SELECT count(*) FROM sqsql_items") == 1)
        local rows = db.query("SELECT id, id, label FROM sqsql_items")
        assert(rows.len() == 1 && rows[0].id == rows[0].id_2 && rows[0].label == label)
        assert(db.execute("DELETE FROM sqsql_items").affectedRows == 1)
        checkRecovery(db, pg)
        assert(!db.isClosed())
    })
    assert(closed.isClosed())
    // Reconnecting after a trusted session must use the new trust store.
    if (caFile != null) checkDefaultTrust(opt)

    checkAsync(opt)

    // Cancel a separate session so normal callback cleanup is tested independently.
    opt.cancellable <- Gio.Cancellable.new()
    sql.withConnection(opt, function(db) {
        opt.cancellable.cancel()
        local cancelled = false
        try { db.query("SELECT 1") }
        catch (e) {
            if (!(e instanceof sqgi.GError) || e.domain != "g-io-error-quark" ||
                e.code != Gio.IOErrorEnum.cancelled) throw e
            cancelled = true
        }
        assert(cancelled && db.isClosed())
    })
    print(driver + " passed\n")
}

local failures = 0
foreach (driver in ["mysql", "mariadb", "postgres"]) {
    try { exercise(driver) }
    catch (e) {
        failures++
        print(driver + " failed: " + e + "\n")
    }
}
if (failures) throw "Live test failures: " + failures
