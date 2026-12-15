# sqsql

Query **SQLite, MySQL, MariaDB and PostgreSQL** from SQGI Squirrel. Use synchronous calls in a script or await the same queries in a GLib or GTK application.
{: .intro }

## Run your first query

With [SQGI and SQLite installed](start/install.md), run `sqgi examples/first-query.nut` from the repository root. The example uses a private in-memory database.

[examples/first-query.nut](../examples/first-query.nut)

You should see **Dune (1965)**. The two values travel separately from the SQL text. The aliases `title` and `year` become keys in the returned table. `withConnection` closes the connection when the callback finishes.

## Try a complete app

[Stockroom](https://github.com/supercamel/sqsql/tree/main/apps/stockroom) uses async SQLite, GTK 4 and an optional Squeeze dashboard. Run `sqgi main.nut --demo --dashboard` in the app directory to try a disposable inventory and read the totals in your browser.

## Choose a starting point

| I want to… | Start here |
|---|---|
| Work with a coding agent | [SQGI skill and setup](https://sqgi.readthedocs.io/en/latest/agents/) and [sqsql topic index](https://sqsql.readthedocs.io/en/latest/llms.txt) |
| Keep a catalogue in a local file | [Your first SQLite database](start/sqlite.md) |
| Use an existing MySQL, MariaDB or PostgreSQL server | [Connect to a server](start/servers.md) |
| Read one value, several rows or a generated ID | [Write queries and read rows](guides/queries.md) |
| Undo several changes together if one fails | [Commit or roll back changes](guides/transactions.md) |
| Keep the main loop responsive | [Async queries and cancellation](guides/async.md) |
| Ship an AppImage or a Windows app | [Package an app with sqgipkg3](guides/packaging.md) |
| Look up a record in an HTTP handler | [Query a database from Squeeze](guides/squeeze.md) |
| Find an option, method or return type | [API index](reference/api.md) |
| Decide what to do after a failure | [Errors and recovery](reference/errors.md) and [troubleshooting](guides/troubleshooting.md) |

## Choose how to run a query

| | Synchronous | Async |
|---|---|---|
| Open a session | `sql.connect(options)` | `await sql.connectAsync(options)` |
| Read rows | `db.query(statement, params)` | `await db.query(statement, params)` |
| Close a session | `db.close()` | `await db.close()` |
| Automatic cleanup | `sql.withConnection` | `sql.withConnectionAsync` |

Squirrel implements the server protocols over Gio streams. SQLite uses the native library through GObject Introspection. Async SQLite runs one SQGI worker per connection. See [driver support and limits](reference/limits.md) before choosing a deployment model.
