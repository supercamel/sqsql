// Exercise the actual Squeeze and sqsql modules without starting a server.
local GLib = import("GLib")
local S = import(vargv[0] + "/squeeze.nut")
local W = import(vargv[1] + "/sqsql/wire.nut")
local rounds = vargv[2].tointeger()
local head = [
    "GET /bench/books/42 HTTP/1.1", "Host: localhost", "Accept: application/json",
    "User-Agent: curl/8.0", "X-Forwarded-Proto: https"
]
local policy = S.Security({})
local book = {id = 42, title = "Dune", year = 1965}
local opt = {secure = false, origin = null, preflight = false, cacheable = true}
local wire = "id\0" + W.be(42, 4) + "title\0" + W.be(4, 4) + "Dune" + "year\0" + W.be(1965, 4)
function measure(label, n, body) {
    for (local i = 0; i < 2200; ++i) body()
    local start = GLib.get_monotonic_time()
    for (local i = 0; i < n; ++i) body()
    print(label + " " + (GLib.get_monotonic_time() - start) + "\n")
}
measure("http", rounds, function() {
    local req = S.parseHead(head, S.defaults)
    local res = S.Response().header("Cache-Control", "no-store").json(book)
    policy.apply(res, opt)
    local enc = S.serialize(res, "HTTP/1.1", true, S.defaults)
    if (req.target != "/bench/books/42" || enc.find("Cache-Control: no-store") == null)
        throw "bad reply"
})
measure("wire", rounds * 4, function() {
    local r = W.Reader(wire)
    if (r.cstring() != "id" || r.big(4) != 42 || r.cstring() != "title" ||
        r.take(r.big(4)) != "Dune" || r.cstring() != "year" || r.big(4) != 1965)
        throw "bad parse"
    r.finish()
})
