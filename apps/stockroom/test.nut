local GLib = import("GLib"), Gio = import("Gio")
local store = import("store.nut")
local loop = GLib.MainLoop.new(null, false), failure = null
local dir = GLib.dir_make_tmp("stockroom-XXXXXX")
local path = GLib.build_filenamev([dir, "stock.db"])

local rejects = async function(task, message) {
    try { await task }
    catch (e) {
        if (e.tostring().contains(message)) return
        throw e
    }
    throw "Expected " + message
}

local check = async function() {
    local update = store.open(path)
    assert((await update()).len() == 0)
    await rejects(update("add", "   "), "name")
    await rejects(update("add", "a\0b"), "name")
    local name = "O'Brien ? 🐿"
    local first = (await update("add", "  " + name))[0]
    assert(first.qty == 1 && first.name == name)
    await rejects(update("add", name), "already used")
    await rejects(update("remove", first.id), "limit")
    await update("add", "Apples")
    await update("more", first.id)
    local rows = await store.open(path)()
    assert(rows[0].name == "Apples" && rows[1].qty == 2)
    local totals = store.summarize(rows)
    assert(totals.items == 2 && totals.units == 3 && totals.empty == 0)
    assert(!("name" in totals) && totals.len() == 3)
    await update("less", first.id)
    assert(store.summarize(await update("less", first.id)).empty == 1)
    await rejects(update("less", first.id), "limit")
    assert((await update("remove", first.id)).len() == 1)
    await rejects(update("more", first.id), "limit")
    assert((await update())[0].name == "Apples")
}
check().then(function(_) { loop.quit() }).catch(function(e) { failure = e; loop.quit() })
loop.run()
Gio.File.new_for_path(path).delete(null)
Gio.File.new_for_path(dir).delete(null)
if (failure != null) throw failure
print("PASS Stockroom validation, persistence, totals and stale edits\n")
