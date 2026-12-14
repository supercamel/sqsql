# Errors and recovery

A synchronous call throws directly. An async call rejects its task, so catch the error around `await`. Keep the original error if a higher layer needs to decide how to recover.

## Identify the error

| Source | Shape | Example |
|---|---|---|
| Database engine | Instance with `message`, `sqlstate` and `code` | A uniqueness constraint failed |
| Option, parameter, state or protocol check | String beginning with `SQL:` | `SQL: connection is busy` |
| Gio | `sqgi.GError` with `domain`, `code` and `message` | A TLS or socket failure |
| SQGI task cancellation | Table with `__cancelled` and `reason` | `task.cancel("stopped")` |
| Application callback | Original thrown value | An unavailable book aborts a reservation |

A database error exposes `message` on every driver. Check the driver-specific field before branching on a code.

| Driver | `sqlstate` | `code` | Example from the tests |
|---|---|---|---|
| SQLite | `null` | Integer | `19` for a constraint failure |
| MySQL and MariaDB | Five-character string | Integer | `"23000"` for an integrity constraint violation |
| PostgreSQL | Five-character string | `null` | `"23505"` for a unique violation |

## Handle a known failure

This fragment assumes a PostgreSQL connection and a table where `title` is unique. It handles a duplicate and passes unrelated errors to the caller.

~~~squirrel
try {
    db.execute("INSERT INTO books(title) VALUES ($1)", ["Dune"])
} catch (e) {
    if (typeof e != "instance" || !("sqlstate" in e) || e.sqlstate != "23505")
        throw e
    print("Title already exists\n")
}
~~~

Inside a [transaction](../guides/transactions.md), let the failure reach the transaction helper. Catch it around the entire call so rollback happens before recovery.

## Decide whether to reuse a connection

1. A rejected parameter or a complete SQL error response normally leaves the session usable. Fix the statement and check any transaction state.
2. A truncated response, invalid framing or interrupted query can lose protocol synchronization. sqsql closes that connection. It discards partial results.
3. After cancelling a task, use `await db.waitIdle()` to wait for cleanup and then check `db.isClosed()`. A cancelled network token stays cancelled.
4. Open a new connection if the previous one closed. A new session has its own temporary tables and transaction state.

sqsql never retries writes automatically. If the connection ended before an acknowledgement arrived, the server may already have applied the change. Check the data using a stable identifier before issuing the write again.
