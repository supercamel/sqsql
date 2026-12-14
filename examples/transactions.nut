local sql = import("../sqsql.nut")

sql.withConnection({driver = "sqlite"}, function(db) {
    db.execute("CREATE TABLE stock(id INTEGER PRIMARY KEY, copies INTEGER)")
    db.execute("INSERT INTO stock VALUES (1, 3), (2, 0)")
    local reserve = "UPDATE stock SET copies = copies - 1 WHERE id = ? AND copies > 0"

    try {
        db.transaction(function(tx) {
            foreach (id in [1, 2]) {
                if (tx.execute(reserve, [id]).affectedRows != 1)
                    throw "Book " + id + " unavailable"
            }
        })
    } catch (e) {
        if (e != "Book 2 unavailable") throw e
        print(e + "\n")
    }

    local count = db.scalar("SELECT copies FROM stock WHERE id = 1")
    print("Copies of book 1 remaining = " + count + "\n")
})
