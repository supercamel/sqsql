# API index

`sql` is the module returned by `import("sqsql.nut")`. `db` is an open connection. `tx` is the handle passed to a transaction callback.

## Open and own a connection

| Module function | Returns | Lifetime |
|---|---|---|
| `sql.connect(options)` | Synchronous connection | Call `db.close()` |
| `sql.connectAsync(options)` | Task resolving to an async connection | Await `db.close()` |
| `sql.withConnection(options, callback)` | Callback result | Closes on return or exception |
| `sql.withConnectionAsync(options, callback)` | Task resolving to the callback result | Waits for the callback and closes on success or error |
| `sql.connectStream(io, options)` | Synchronous server connection | Owns `io` from login onward |
| `sql.connectStreamAsync(io, options)` | Task resolving to an async server connection | Owns `io` from login onward |

See [connection options](connections.md) for accepted keys and [existing streams](connections.md#supply-an-open-stream) for ownership details. Use an ordinary callback with `withConnection`. Use `withConnectionAsync` if the callback needs to await database work.

## Query and change data

The following methods exist on both connection types. On async connections each returns a task resolving to the value shown. `params` defaults to an empty array.

| Method | Value | No matching rows |
|---|---|---|
| [`db.execute(sql, params)`](results.md#result-table) | Result table including metadata | Result with an empty `rows` array |
| [`db.query(sql, params)`](../guides/queries.md#keep-column-order) | Array of row tables | `[]` |
| [`db.one(sql, params)`](../guides/queries.md#read-a-value-or-a-row) | First row table | `null` |
| [`db.scalar(sql, params)`](../guides/queries.md#read-a-value-or-a-row) | First value in the first row | `null` |
| [`db.transaction(callback)`](../guides/transactions.md) | Callback result after successful commit | Depends on the callback |

Each query method accepts one nonempty SQL statement without embedded NUL. See [parameter types](results.md#bound-values) and [driver limits](limits.md#query-limits).

## Manage the session

Use `isClosed` to check the local connection state. After cancelling a task, use `waitIdle` before you call `close`.

| Method | Contract |
|---|---|
| `db.isClosed()` | Immediate boolean on both connection types. Reports local state without contacting the server. |
| `db.close()` | Releases the connection. Await it on an async connection. Closing again after completion is safe. |
| `db.waitIdle()` | Async only. Resolves after the current operation finishes or immediately if idle. |

An async connection rejects overlapping calls, including a close during a query. Use [separate connections for independent tasks](../guides/async.md#run-independent-queries-together). Use the callback's `tx` handle for all statements within an async transaction.

Exceptions propagate to synchronous callers. Async callers receive a rejected task that throws when awaited. See [errors and recovery](errors.md).
