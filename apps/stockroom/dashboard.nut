local S = import("squeeze.nut")

// This closure receives only integer totals. No route reads from SQLite.
return function(summary) {
    local server = S.DevelopmentServer({connections = 8, handlers = 4, responseBytes = 8192})
        .allow_loopback()
    local read = {public = true, bodyBytes = 0}
    local schema = {items = "integer", units = "integer", empty = "integer"}
    server.get("/summary", {public = true, bodyBytes = 0, output = schema}, @(req) summary())
    server.get("/", read, function(req, res) {
        local s = summary()
        local html = @"<!doctype html>
<html lang='en'><meta charset='utf-8'>
<meta name='viewport' content='width=device-width,initial-scale=1'>
<link rel='stylesheet' href='/screen.css'><title>Stockroom</title>
<main><header><b>Stockroom</b><span>Local snapshot</span></header>
<h1>Stock on hand</h1>
<dl><div><dt>Total units</dt><dd>" + s.units + @"</dd></div>
<div><dt>Items tracked</dt><dd>" + s.items + @"</dd></div>
<div><dt>Out of stock</dt><dd>" + s.empty + @"</dd></div></dl>
<footer><a href='/'>Refresh totals</a><a href='/summary'>View JSON</a></footer>
</main></html>"
        res.header("Cache-Control", "no-store").bytes(html, "text/html; charset=utf-8")
    })
    server.get("/screen.css", read, S.asset(@"
body { margin:0; background:#f5f3eb; color:#183b37; font:17px system-ui,sans-serif }
main { margin:8vh auto; max-width:860px; padding:0 6vw }
header,footer { display:flex; justify-content:space-between; align-items:center }
header { border-bottom:1px solid #bfc8bb; padding-bottom:1.1rem }
b { font-size:1.35rem; letter-spacing:-.05em }
b:before { content:''; display:inline-block; width:.72em; height:.72em; margin-right:.4em;
 background:repeating-linear-gradient(90deg,#0c7566 0 22%,transparent 22% 37%) }
h1 { font-size:clamp(2.5rem,7vw,4.6rem); letter-spacing:-.065em; margin:1.2em 0 .45em }
dl { display:grid; grid-template-columns:repeat(3,1fr); gap:12px; margin-bottom:2rem }
div { background:#e1e8dc; border-radius:16px; padding:1.5rem }
div:first-child { background:#11594e; color:#fff }
div:last-child { background:#ffe1b8; color:#683509 }
dd { margin:.4em 0 0; font-size:clamp(2.5rem,7vw,4.6rem); letter-spacing:-.05em; font-weight:650 }
a { color:inherit; text-underline-offset:4px }
@media(max-width:640px) {
 dl { grid-template-columns:1fr }
 div { display:flex; justify-content:space-between; align-items:center }
 dd { margin:0 }
}", "text/css"))
    local port = server.listen(0)
    return {url = "http://127.0.0.1:" + port, stop = @() server.stop()}
}
