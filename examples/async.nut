local sql = import("../sqsql.nut")
local GLib = import("GLib")
local loop = GLib.MainLoop.new(null, false)
local failure = null

sql.withConnectionAsync({driver = "sqlite"}, async function(db) {
    await db.execute("CREATE TABLE books(title TEXT)")
    return await db.transaction(async function(tx) {
        await tx.execute("INSERT INTO books VALUES (?)", ["Dune"])
        return await tx.scalar("SELECT title FROM books")
    })
}).then(function(title) {
    print(title + "\n")
    loop.quit()
}).catch(function(e) {
    failure = e
    loop.quit()
})

loop.run()
if (failure != null) throw failure
