local GLib = import("GLib")
local sql = import("sqsql.nut")

return function(app) {
    local dir = GLib.build_filenamev([GLib.get_user_data_dir(), "sqsql-books"])
    if (GLib.mkdir_with_parents(dir, 448) != 0) throw "Cannot create " + dir
    local options = {driver = "sqlite", database = GLib.build_filenamev([dir, "books.db"])}

    // Seed the demo once, before the server starts accepting requests.
    sql.withConnection(options, function(db) {
        db.execute("CREATE TABLE IF NOT EXISTS books(slug TEXT PRIMARY KEY, title TEXT)")
        db.execute("INSERT OR IGNORE INTO books VALUES (?, ?)", ["dune", "Dune"])
    })

    local policy = {
        public = true, bodyBytes = 0,
        output = {type = "object", fields = {title = "string"}}
    }
    app.get("/books/:slug", policy, async function(req, res) {
        local book = await sql.withConnectionAsync(options, async function(db) {
            return await db.one("SELECT title FROM books WHERE slug = ?", [req.params.slug])
        })
        if (req.cancelled) return
        if (book == null) return res.status(404)
        res.json(book)
    })
}
