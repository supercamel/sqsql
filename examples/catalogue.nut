local sql = import("../sqsql.nut")

sql.withConnection({driver = "sqlite"}, function(db) {
    db.execute("CREATE TABLE books(id INTEGER PRIMARY KEY, title TEXT, year INTEGER)")
    local insert = "INSERT INTO books(title, year) VALUES (?, ?) RETURNING id"
    local id = db.scalar(insert, ["Dune", 1965])
    db.scalar(insert, ["The Left Hand of Darkness", 1969])

    local book = db.one("SELECT title FROM books WHERE id = ?", [id])
    print("Added " + book.title + "\n")

    local rows = db.query("SELECT title, year FROM books WHERE year >= ? ORDER BY year", [1960])
    foreach (row in rows) print(row.year + "  " + row.title + "\n")
})
