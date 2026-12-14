# Troubleshooting

Start by running `sqgi examples/first-query.nut` from the checkout if you use SQLite. For server connections, run the [read-only server example](../start/servers.md). These isolate setup problems from queries that need a particular schema.

## Loading the library

| Symptom | What to check |
|---|---|
| Import of `sqsql.nut` or a driver fails | Copy the entry file and the complete `sqsql/` directory. Check the path relative to the importing script. |
| `install g-ir-compiler or provide …typelib` | Put the compiler and GLib GIR on the build machine or [ship the compiled metadata](../start/install.md#prepare-the-gi-metadata). |
| SQLite library fails to load | Match the typelib to the operating system and verify that the SQLite and GLib libraries are available to the process. |
| Sync SQLite works but async SQLite fails at startup | Set `SQSQL_SQGI` to the SQGI executable. Include `sqsql/sqlite-worker.nut` in the distribution. Check `sqgi examples/async.nut` in the same environment. |
| `sqgipkg3` reports a missing module | Install sqsql in the build machine's SQGI prefix and [check the manifest](packaging.md#2-declare-the-module-and-runtime-files). |
| `sqgicheck` reports `SQGI110` but `sqgi main.nut` works | The recursive checker in SQGI 0.3.19 can miss installed modules. Run `sqgicheck --no-recursive` with each app script as an argument, then verify the imports by running the app. |
| A packaged app reports `failed to load script: sqsql/sqsql/sqlite-worker.nut` | Update the installed sqsql scripts and rebuild with SQGI 0.3.23 or later inside the bundle. See the [Squeeze packaging guide](squeeze.md#package-the-server). |

## Opening a connection

**A certificate is rejected.** Check the host name, server certificate and configured trust store. For the test servers, use the generated CA for the current run. The temporary CA changes between runs. A successful earlier login with another trust store does not confer trust on a later connection.

**A socket cannot be opened.** On Linux pass the entire socket filename. If the path is relative, run the script from the expected working directory. Windows clients use `host` and `port`. The Linux test stack exposes only sockets in its default mode. Use the [TLS test stack](../contributing/testing.md#tls-and-wine) for loopback TCP tests.

**The server requests an unsupported authentication method.** Check [driver support](../reference/limits.md#authentication). Full password exchange needs TLS or a trusted Unix socket.

## Running a statement

| Symptom | Likely cause and next step |
|---|---|
| Parameter count mismatch | Check the placeholder dialect and array length. A quoted `'?'` is a literal. |
| `scalar` returned `null` | Check for no rows versus a row containing SQL NULL with [`one`](queries.md#read-a-value-or-a-row). |
| A number is a string | Check [numeric conversions](../reference/results.md#numbers). Exact decimals and large unsigned integers can require strings. |
| SQLite reports a busy database | Finish the other writer's transaction. Check the configured lock timeout before retrying. |
| A table disappeared | A new in-memory connection starts empty. Check the file path or reuse the original session. |
| `transaction aborted by server` | Look for the first statement error. Let it propagate out of the transaction callback. |

## Waiting for async work

If the program exits before a query completes, run a [GLib main loop](async.md#run-a-standalone-program) or use the application's existing loop. If `connection is busy` appears, await the earlier task. In a transaction, use `tx` instead of the reserved parent connection.

After cancellation, `await db.waitIdle()` waits for cleanup. If the connection has closed, open another. See [errors and recovery](../reference/errors.md) before attempting a write again.
