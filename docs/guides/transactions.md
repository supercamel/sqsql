# Commit or roll back changes

A reader wants to reserve two books. If the second book is out of stock, the first copy should remain available to someone else. Run both updates in one transaction.

## Reserve both books

Run `sqgi examples/transactions.nut`. The example creates an in-memory database with three copies of book 1 and none of book 2.

[examples/transactions.nut](../../examples/transactions.nut)

The condition `copies > 0` makes an unavailable book affect zero rows. The callback throws, so the earlier decrement rolls back too. You should see

~~~text
Book 2 unavailable
Copies of book 1 remaining = 3
~~~

Change `(2, 0)` to `(2, 1)` and run it again. Both updates now succeed and book 1 has two copies left.

## Return a value after commit

`db.transaction(callback)` starts a transaction, passes `tx` to the callback and commits if the callback succeeds. The caller receives the callback result only after commit. For example, on the SQLite `stock` table above you can return the new count.

~~~squirrel
local remaining = db.transaction(function(tx) {
    local update = "UPDATE stock SET copies = copies + ? WHERE id = ?"
    if (tx.execute(update, [2, 1]).affectedRows != 1) throw "Unknown book"
    return tx.scalar("SELECT copies FROM stock WHERE id = ?", [1])
})
~~~

A commit can fail even after the callback returns, for example when SQLite checks a deferred foreign key. Catch errors around the whole `transaction` call. Let the helper manage `BEGIN`, `COMMIT` and `ROLLBACK`. It rejects nested transactions. Use transactional tables and keep statements that implicitly commit outside the callback.

## Use an async transaction

On an async connection, await the transaction and each statement. This example assumes `db` is an async SQLite connection with the same table.

~~~squirrel
local count = await db.transaction(async function(tx) {
    await tx.execute("UPDATE stock SET copies = copies + 1 WHERE id = ?", [1])
    return await tx.scalar("SELECT copies FROM stock WHERE id = ?", [1])
})
~~~

The outer `db` stays busy until commit or rollback completes. Issue statements through `tx` inside the callback. That handle expires when the callback ends. If the callback leaves a statement pending, sqsql waits for it and rolls back.

## Recover from a failure

- Throwing from a callback or rejecting its task triggers rollback where possible. If rollback fails, sqsql closes the connection and propagates the original error.
- A PostgreSQL statement error can leave the transaction aborted even if the callback catches the error. sqsql checks the server state before committing.
- SQLite's `ON CONFLICT ROLLBACK` can end the transaction immediately. sqsql blocks later statements inside that callback to prevent accidental writes in autocommit mode.

See [cancellation](async.md#cancel-work) for the difference between cancelling a task and interrupting I/O.
