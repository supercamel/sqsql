# Async queries and cancellation

Choose `connectAsync` or `withConnectionAsync` when the program needs to handle events while a database call is pending. The connection methods have the same names and result shapes as their synchronous counterparts.

## Run a standalone program

Run `sqgi examples/async.nut`. It prints `Dune` after the transaction commits and the connection closes.

[examples/async.nut](../../examples/async.nut)

The GLib loop runs until the success or error handler calls `quit`. In a GTK application with a running main loop, call the library from an async function and let GTK drive the loop.

In a [Squeeze route](squeeze.md), await the query inside the handler. Squeeze runs the loop and can serve other requests while the database is busy.

## Keep a session open

Use `await sql.connectAsync(options)` to keep the same server session, temporary tables or in-memory database across calls. Await `close` when the session is finished. `isClosed` returns a boolean immediately.

~~~squirrel
local db = await sql.connectAsync({driver = "sqlite"})
local answer = await db.scalar("SELECT ?", [42])
await db.close()
~~~

Prefer `withConnectionAsync` when a callback owns the whole session. It waits for the task the callback returns, closes the connection on either outcome, and passes the result or error to the caller.

## Run independent queries together

Each connection can run one operation at a time. A second query or close on a busy connection rejects immediately. Start independent operations on separate connections. Inside an async function you can await both results with `sqgi.all`.

~~~squirrel
local options = {driver = "sqlite"}
local values = await sqgi.all([
    sql.withConnectionAsync(options, @(db) db.scalar("SELECT 11")),
    sql.withConnectionAsync(options, @(db) db.scalar("SELECT 22"))
])
~~~

Here `values` is `[11, 22]`. These are separate in-memory databases. For operations that depend on the same session or transaction, use sequential awaits and the [transaction handle](transactions.md#use-an-async-transaction).

## Cancel work

| Goal | Call | What happens |
|---|---|---|
| Stop waiting for a task | `task.cancel("stopped")` | The task rejects immediately. Work already issued may still finish. |
| Interrupt network I/O | `token.cancel()` on the supplied `Gio.Cancellable` | A cancelled in-flight query closes the connection. |
| Wait for cleanup | `await db.waitIdle()` | Waits for the current operation to finish. It does not return its query result. |

For example, pass a cancellable when opening a server connection. This fragment assumes `options` contains your [server settings](../reference/connections.md#server-options).

~~~squirrel
local Gio = import("Gio")
local settings = clone options
local token = Gio.Cancellable.new()
settings.cancellable <- token
local db = await sql.connectAsync(settings)
~~~

Call `token.cancel()` from a Stop button or timer. Handle the rejected task where you await the operation. Use a fresh cancellable for a new connection. SQLite accepts no `cancellable` option.

!!! warning "A cancelled wait can leave a write in progress"
    Cancelling the transaction task while its callback is pending requests rollback after the callback finishes. Once a commit has been sent, cancellation cannot undo it. After cancelling a task, wait for `db.waitIdle()` and check `db.isClosed()` before reusing the connection. Check the stored data before repeating a write whose outcome is unknown.

## How the drivers run

MySQL, MariaDB and PostgreSQL use Gio async connect, TLS, read, write and close operations. The Squirrel protocol code resumes as data arrives.

Async SQLite starts a persistent SQGI process for each open connection. The worker owns the native SQLite handle and exchanges requests over private Gio pipes. Waiting for a file lock and stepping a query happen in the worker. Closing the connection waits for the worker to exit. Reusing a session avoids starting a new process for every statement.

Results are buffered in memory on all four drivers. Large result decoding and your own callback code can still take time on the main loop.
