# Your first SQLite database

Build a two-book catalogue, retrieve one record by its generated ID and list the books by year. This example requires the [SQLite runtime](install.md#choose-the-runtime-dependencies). It needs no server.

## 1. Run the catalogue

From the checkout, run `sqgi examples/catalogue.nut`.

[examples/catalogue.nut](../../examples/catalogue.nut)

The output should be

~~~text
Added Dune
1965  Dune
1969  The Left Hand of Darkness
~~~

## 2. Trace the queries

1. `withConnection` opens a private in-memory database and passes the connection to the callback.
2. `execute` creates the table. Each subsequent `?` receives the corresponding array entry.
3. `INSERT … RETURNING id` produces a row. `scalar` extracts the first value, which `one` uses to look up the book.
4. `query` returns an array of row tables. `ORDER BY year` establishes the iteration order.

The database disappears when the callback returns or throws. Running the program again starts with an empty catalogue.

## 3. Keep the data between runs

Save the following as `shelf.nut` beside `sqsql.nut`. Choose a new output file. This version creates the table only once and seeds it only when empty.

~~~squirrel
local sql = import("sqsql.nut")
local options = {driver = "sqlite", database = "shelf.db"}

sql.withConnection(options, function(db) {
    db.execute("CREATE TABLE IF NOT EXISTS books(title TEXT)")
    if (db.scalar("SELECT count(*) FROM books") == 0)
        db.execute("INSERT INTO books VALUES (?)", ["Dune"])
    print(db.scalar("SELECT count(*) FROM books") + " book(s)\n")
})
~~~

Run `sqgi shelf.nut` twice from the same directory. Each run prints `1 book(s)`. Relative database paths start at the process working directory. Use an absolute path if your launcher changes directories.

!!! note "One in-memory database per connection"
    Opening two connections with `database = ":memory:"` gives each a separate database. Reuse one connection to share temporary state. To share committed records across connections, open the same database file.

## 4. Handle competing writes

The SQLite `timeout` option controls how many seconds a writer waits for a lock. Its default is 15. Use `timeout = 0` for an immediate busy error. In a desktop app, [async SQLite](../guides/async.md#how-the-drivers-run) lets the main loop keep working during that wait.

Next, try [updating several records together](../guides/transactions.md) or [reading a result table](../reference/results.md).
