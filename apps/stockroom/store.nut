local sql = import("sqsql.nut")

local function summarize(rows) {
    local units = 0, empty = 0
    foreach (row in rows) {
        units += row.qty
        if (row.qty == 0) empty++
    }
    return {items = rows.len(), units = units, empty = empty}
}

// Return a new snapshot only after the change commits. SQL predicates also
// protect against stale buttons when two windows use the same database.
local function open(path) {
    local options = {driver = "sqlite", database = path, timeout = 2}
    return function(action = "read", value = null) {
        return sql.withConnectionAsync(options, async function(db) {
            await db.execute(@"CREATE TABLE IF NOT EXISTS stock(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT UNIQUE COLLATE NOCASE NOT NULL,
                qty INTEGER NOT NULL CHECK(qty BETWEEN 0 AND 9999))")

            return await db.transaction(async function(tx) {
                if (action == "demo") {
                    await tx.execute(@"INSERT INTO stock(name,qty) VALUES
                        ('Binding clips',24), ('Graphite pencils',12), ('Kraft envelopes',6),
                        ('Label tape',0), ('Sketch pads',3)")
                } else if (action == "add") {
                    local name = strip(value)
                    if (name.len() == 0 || name.len() > 160 || name.contains("\0"))
                        throw "Use a name between 1 and 160 bytes."
                    local added = await tx.execute(@"INSERT OR IGNORE INTO stock(name,qty)
                        SELECT ?, 1 WHERE (SELECT count(*) FROM stock) < 100", [name])
                    if (!added.affectedRows) throw "Name already used or all 100 slots are full."
                } else if (action != "read") {
                    local changes = {
                        more = "UPDATE stock SET qty = qty + 1 WHERE id = ? AND qty < 9999",
                        less = "UPDATE stock SET qty = qty - 1 WHERE id = ? AND qty > 0",
                        remove = "DELETE FROM stock WHERE id = ? AND qty = 0"
                    }
                    if (!(action in changes)) throw "Unknown stock action."
                    local result = await tx.execute(changes[action], [value])
                    if (!result.affectedRows) throw "Item changed or limit reached. Reload the list."
                }
                return await tx.query("SELECT id, name, qty FROM stock ORDER BY name")
            })
        })
    }
}

return {open = open, summarize = summarize}
