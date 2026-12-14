# Write queries and read rows

Pick a method based on the value you want back. These examples assume an open synchronous connection named `db` and the `books` table from the [SQLite tutorial](../start/sqlite.md). On an [async connection](async.md), await each call.

## Bind the values

Pass SQL as the first argument and a positional array as the second. Values can be strings, integers, floats, booleans or `null`. Leave out the array when the SQL has no parameters.

~~~squirrel
local title = "Alice's Adventures in Wonderland"
local book = db.one("SELECT id FROM books WHERE title = ?", [title])
~~~

Use `?` on SQLite, MySQL and MariaDB. PostgreSQL numbers its parameters from `$1`. The first array entry corresponds to `$1` even if you reference it twice.

~~~squirrel
local rows = db.query("SELECT title FROM books WHERE year BETWEEN $1 AND $2",
                      [1960, 1969])
~~~

Single quotes make a placeholder part of a literal string. Leave the placeholder unquoted. Bind data values only. For a selectable sort column, choose between known SQL expressions in your program.

~~~squirrel
local order = newestFirst ? "year DESC, id" : "year ASC, id"
local sqlText = "SELECT title, year FROM books ORDER BY " + order + " LIMIT 10"
local rows = db.query(sqlText)
~~~

## Read a value or a row

`scalar` returns the first column of the first row. Use a SQL aggregate when you need a count.

~~~squirrel
local count = db.scalar("SELECT count(*) FROM books WHERE year < ?", [1970])
~~~

If the query returns no rows, `scalar` returns `null`. It also returns `null` when the first value is SQL NULL. Use `one` to tell them apart.

~~~squirrel
local row = db.one("SELECT year FROM books WHERE id = ?", [42])
if (row == null) print("Unknown book\n")
else if (row.year == null) print("Year unknown\n")
else print(row.year + "\n")
~~~

## Keep column order

`query` returns an array of tables, including an empty array when nothing matches. Use `execute` if you also need the column order. Its `columns` array contains the exact keys in each row.

~~~squirrel
local result = db.execute("SELECT title, year FROM books ORDER BY id LIMIT 20")
foreach (row in result.rows) {
    foreach (name in result.columns) print(name + " = " + row[name] + "\n")
}
~~~

!!! note "Limit large reads in SQL"
    All methods collect the full result, even `one` and `scalar`. When only the newest book matters, use `ORDER BY year DESC, id LIMIT 1`.

## Read a generated ID

Use `RETURNING` on SQLite and PostgreSQL. Substitute `$1` for `?` on PostgreSQL.

~~~squirrel
local id = db.scalar("INSERT INTO books(title) VALUES (?) RETURNING id", ["Dune"])
~~~

For a MySQL or MariaDB table with an auto-incrementing key, read `insertId` on the result of that insert.

~~~squirrel
local change = db.execute("INSERT INTO books(title) VALUES (?)", ["Dune"])
print(change.insertId + "\n")
~~~

To check how many rows a write changed, use `change.affectedRows`. See [results and data types](../reference/results.md) for driver-specific details.
