// Headless end-to-end test. Only this test needs the Soup 3 client.
local Soup = import("Soup", "3.0"), GLib = import("GLib"), Gio = import("Gio")
local store = import("store.nut"), dashboard = import("dashboard.nut")
local dir = GLib.dir_make_tmp("stockroom-http-XXXXXX")
local path = GLib.build_filenamev([dir, "stock.db"])
local update = store.open(path)
local session = Soup.Session.new()
local loop = GLib.MainLoop.new(null, false)
local server = null, failure = null

local request = async function(method, route, expected) {
    local message = Soup.Message.new(method, server.url + route)
    message.get_request_headers().append("Origin", server.url)
    local body = await session.send_and_read_async(message, GLib.PRIORITY_DEFAULT)
    assert(message.get_status() == expected)
    return body.get_data()
}

local check = async function() {
    local rows = await update("demo")
    local totals = store.summarize(rows)
    server = dashboard(@() totals)
    local page = await request("GET", "/", 200)
    assert(page.contains("45") && !page.contains(rows[0].name))
    assert((await request("GET", "/screen.css", 200)).contains("body"))
    local data = sqgi.json.parse(await request("GET", "/summary", 200))
    assert(data.len() == 3 && data.items == 5 && data.units == 45 && data.empty == 1)
    await request("POST", "/summary", 405)
    totals = store.summarize(await update("more", rows[0].id))
    assert(sqgi.json.parse(await request("GET", "/summary", 200)).units == 46)
}

local timeout = sqgi.timeout_add(15000, function() {
    failure = "Dashboard test timed out"
    loop.quit()
    return false
})
check().then(function(_) { loop.quit() }).catch(function(e) { failure = e; loop.quit() })
loop.run()
if (failure != "Dashboard test timed out") sqgi.source_remove(timeout)
if (server != null) server.stop()
session.abort()
local file = Gio.File.new_for_path(path)
if (file.query_exists(null)) file.delete(null)
Gio.File.new_for_path(dir).delete(null)
if (failure != null) throw failure
print("PASS Stockroom loopback HTML, CSS, read-only JSON and changing totals\n")
