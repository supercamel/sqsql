# sqsql

Use SQLite, MySQL, MariaDB and PostgreSQL from [SQGI Squirrel](https://github.com/supercamel/sqgi) on Linux and Windows. Run queries synchronously in scripts or await them on a GLib or GTK event loop.

[**Documentation**](docs/index.md) · [Installation](docs/start/install.md) · [Runnable examples](examples/) · [API index](docs/reference/api.md)

[Agent guide](AGENTS.md) · [SQGI skill](https://github.com/supercamel/sqgi/tree/master/skills/sqgi) · [Stockroom desktop app](apps/stockroom/README.md) · [llms.txt](llms.txt)

## Try it locally

With [Ooblerg](docs/start/install.md#install-with-ooblerg), install the `sqsql` package and use `local sql = import("sqsql.nut")` from your application. The package includes the async SQLite worker and precompiled bindings.

With SQGI and the [SQLite runtime](docs/start/install.md#choose-the-runtime-dependencies) installed, run the first example from a checkout.

~~~sh
git clone https://github.com/supercamel/sqsql.git
cd sqsql
sqgi examples/first-query.nut
~~~

The example prints **Dune (1965)** using a private in-memory database. To add sqsql to an application, copy [sqsql.nut](sqsql.nut) and the [sqsql/](sqsql/) directory together. Save this script alongside them.

~~~squirrel
local sql = import("sqsql.nut")

sql.withConnection({driver = "sqlite"}, function(db) {
    db.execute("CREATE TABLE books(id INTEGER PRIMARY KEY, title TEXT)")
    local id = db.scalar("INSERT INTO books(title) VALUES (?) RETURNING id", ["Dune"])
    local book = db.one("SELECT title FROM books WHERE id = ?", [id])
    print(book.title + "\n")
})
~~~

To keep the data across runs, follow the [file-backed SQLite tutorial](docs/start/sqlite.md#3-keep-the-data-between-runs).

## Connect to a server

Squirrel implements the server protocols over Gio streams. TCP connections use TLS by default. Each driver accepts its own SQL placeholders.

| Driver | Default TCP port | Parameterized query |
|---|---:|---|
| `mysql` or `mariadb` | 3306 | `db.one("SELECT ? AS title", ["Dune"])` |
| `postgres` or `postgresql` | 5432 | `db.one("SELECT $1::text AS title", ["Dune"])` |

Try the [read-only server example](docs/start/servers.md), review [connection options](docs/reference/connections.md), or [start the local test databases](docs/contributing/testing.md#local-servers).

## Async

Use `await sql.connectAsync(options)` for a long-lived session or `sql.withConnectionAsync` for automatic cleanup. Inside an async function with a running GLib main loop, you can write

~~~squirrel
local title = await sql.withConnectionAsync({driver = "sqlite"}, async function(db) {
    return await db.scalar("SELECT ?", ["Dune"])
})
~~~

Server drivers use Gio async I/O. Async SQLite uses a persistent SQGI worker per connection. Each connection permits one operation at a time. See the [standalone example](examples/async.nut) and [async and cancellation guide](docs/guides/async.md).

## Explore the library

- [Package an app with sqgipkg3](docs/guides/packaging.md) for Linux or Windows.
- [Query SQLite from a Squeeze route](docs/guides/squeeze.md) and package the server.
- [Bind parameters and read results](docs/guides/queries.md) or [commit and roll back changes](docs/guides/transactions.md).
- Check [data conversions](docs/reference/results.md), [errors and recovery](docs/reference/errors.md) and [driver limits](docs/reference/limits.md).
- [Run the test suites](docs/contributing/testing.md), including TLS and Windows under Wine.
- [Build the Read the Docs site](docs/contributing/docs.md) locally with MkDocs.
