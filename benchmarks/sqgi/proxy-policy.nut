// Exercise Squeeze's real policy and response code without sockets or SQL.
local GLib = import("GLib")
if (vargv.len() != 2) throw "Expected the Squeeze directory and iteration count"
local S = import(vargv[0] + "/squeeze.nut")
local rounds = vargv[1].tointeger()
if (rounds < 2) throw "Use at least two iterations to cover both requests"

local policy = S.Security({})
local head = ["GET /bench/books/42 HTTP/1.1", "Host: localhost"]
local requests = [S.parseHead(head, S.defaults)]
head.append("Cookie: theme=dark")
requests.append(S.parseHead(head, S.defaults))
foreach (req in requests) req.secure <- true

// Pin Date so every response can be checked byte for byte, even across seconds.
local fields = ["Date: Sun, 06 Nov 1994 08:49:37 GMT",
    "Cache-Control: public, max-age=60", "Server-Timing: db;dur=0.234"]
foreach (pair in policy.common) fields.append(pair.join(": "))
local function render(req) {
    local plan = policy.inspect(req)
    local res = S.Response(true)
    foreach (line in fields) res.headers.append(S.parseResponseField(line))
    res.bytes("123", "application/json")
    policy.apply(res, plan, true)
    return S.serialize(res, "HTTP/1.1", true, S.defaults)
}

local expected = [render(requests[0]), render(requests[1])]
foreach (i, encoded in expected) {
    local cache = i ? "no-store" : "public, max-age=60"
    if (!encoded.contains("\r\ncache-control: " + cache + "\r\n")) throw "Incorrect cache policy"
    if (!i && !encoded.contains("\r\nVary: Cookie, Authorization\r\n")) throw "Missing Vary"
    foreach (pair in policy.common) {
        local line = "\r\n" + pair[0].tolower() + ": " + pair[1] + "\r\n"
        if (!encoded.contains(line)) throw "Missing or changed " + pair[0]
    }
}

local function measure(n) {
    local start = GLib.get_monotonic_time()
    for (local i = 0; i < n; ++i) {
        if (render(requests[i & 1]) != expected[i & 1]) throw "Response changed during benchmark"
    }
    return GLib.get_monotonic_time() - start
}
measure(1800)
print(format("proxy-policy %d responses in %d us\n", rounds, measure(rounds)))
