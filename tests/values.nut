// Run the same value checks against real databases, including SQLite.
return function(db, driver) {
    local pg = driver == "postgres"
    local minimum = -9223372036854775807 - 1
    // MySQL's parameter NULL bitmap starts at bit 0, the row bitmap at bit 2.
    // Place NULL on both sides of each byte boundary with distinct neighbours.
    local values = [null, minimum, -1, 0, 1, null, null, null, null, 9,
        9223372036854775807, 11, 12, null, null, null, null, 17]
    local fields = []
    foreach (i, _ in values) {
        local expr = pg ? "$" + (i + 1) + "::bigint" : "CAST(? AS SIGNED)"
        fields.append(expr + " AS n" + i)
    }
    local row = db.one("SELECT " + fields.join(", "), values)
    foreach (i, expected in values) {
        local got = row["n" + i]
        if (typeof got != typeof expected || got != expected)
            throw driver + " failed to round-trip parameter " + (i + 1)
    }

    // Preserve column order, including aliases that already look like generated names.
    local result = db.execute("SELECT 1 AS x, 2 AS x_2, 3 AS x, 4 AS x, 5 AS x_2, 6 AS len")
    assert(result.columns.join(",") == "x,x_2,x_3,x_4,x_2_2,len")
    foreach (i, key in result.columns) assert(result.rows[0][key] == i+1)

    // Placeholders in literals, comments and bound values must remain literal.
    local param = pg ? "$1::text" : "?"
    local text = "a 'quoted' ? $1 -- ; /* ? */ 🐿"
    local pair = db.one("SELECT '? $1' AS a, " + param + " AS b /* ? $2 */", [text])
    assert(pair.a == "? $1" && pair.b == text)

    local mismatch = null
    try { db.execute("SELECT 1", [1]) }
    catch (e) { mismatch = e }
    if (pg) assert(mismatch != null && mismatch.sqlstate == "08P01")
    else assert(mismatch == "SQL: expected 0 parameters, received 1")
    assert(db.scalar("SELECT 0") == 0 && db.scalar("SELECT 1 WHERE 1 = 0") == null)
}
