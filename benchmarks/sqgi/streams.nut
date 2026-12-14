// Exercise binary reads, task completion and coroutine wakeup in memory.
local GLib = import("GLib")
local Gio = import("Gio")
local loop = GLib.MainLoop.new(null, false)
local ok = false
local err = null
local count = 50000
local run = async function() {
    local data = GLib.Bytes.new("a\x00b\xff")
    local start = 0
    for (local i = -2500; i < count; ++i) {
        if (i == 0) start = GLib.get_monotonic_time()
        local s = Gio.MemoryInputStream.new_from_bytes(data)
        local chunk = await s.read_bytes_async(4, 0)
        if (chunk.get_data() != "a\x00b\xff") throw "mismatched read"
    }
    return GLib.get_monotonic_time() - start
}
run().then(function(us) {
    print(count + " reads in " + us + " us\n")
    ok = true
    loop.quit()
}, function(e) {
    err = e
    loop.quit()
})
sqgi.timeout_add(15000, function() { loop.quit(); return false })
loop.run()
if (err != null) throw err
assert(ok)
