local sql = import("../sqsql.nut")

sql.withConnection({driver = "sqlite"}, function(db) {
    local row = db.one("SELECT ? AS title, ? AS year", ["Dune", 1965])
    print(row.title + " (" + row.year + ")\n")
})
