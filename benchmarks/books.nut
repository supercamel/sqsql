local GLib = import("GLib")
local S = import("squeeze.nut")
local sql = import("sqsql.nut")
local function env(name, fallback) {
    local value = GLib.getenv(name)
    return value == null ? fallback : value
}
local options = {
    driver = "postgres", user = env("PGUSER", "sqsqlbench"),
    database = env("PGDATABASE", "sqsqlbench"), password = env("PGPASSWORD", ""),
    socket = env("PGHOST", "/var/run/postgresql") + "/.s.PGSQL." + env("PGPORT", "5432"),
    timeout = 3
}

local rate = {rate = 3000, burst = 3200}
local app = S.DevelopmentServer({connections = 32},
    {requests = rate, requestsPerIp = rate, startsPerIp = {rate = 160, burst = 240}}).allow_loopback()
local www = GLib.getenv("BOOKS_WWW")
if (www != null) {
    local publicGet = {public = true, bodyBytes = 0}
    local index = S.asset(GLib.file_get_contents(www + "/index.html"), "text/html; charset=utf-8", true)
    local style = S.asset(GLib.file_get_contents(www + "/style.css"), "text/css; charset=utf-8", true)
    app.get("/", publicGet, index)
    app.get("/index.html", publicGet, index)
    app.get("/style.css", publicGet, style)
}

local policy = {
    public = true, bodyBytes = 0,
    output = {type = "object", fields = {id = "integer", title = "string", year = "integer"}}
}
app.get("/bench/ping", policy, function(req, res) {
    res.header("Cache-Control", "no-store").json({id = 42, title = "Dune", year = 1965})
})

// Each slot owns at most one connection. Hand it directly to the oldest
// queued request. A null slot will reconnect lazily after a restart.
local available = array(8, null)
local pending = []
local function release(db) {
    if (pending.len()) pending.remove(0).resolve(db)
    else available.append(db)
}
local numeric = regexp("^[1-9][0-9]*$")
app.get("/bench/books/:id", policy, async function(req, res) {
    local raw = req.params.id
    if (raw.len() > 5 || !numeric.match(raw)) return res.status(400)
    local db, book
    if (available.len()) db = available.pop()
    else {
        if (pending.len() >= 16) return res.status(503)
        local ready = sqgi.Task()
        pending.append(ready)
        db = await ready
    }
    if (req.cancelled) {
        release(db)
        return
    }
    local started = GLib.get_monotonic_time()
    try {
        if (db == null || db.isClosed()) db = await sql.connectAsync(options)
        book = await db.one("SELECT id, title, year FROM public.books WHERE id = $1::integer",
                            [raw.tointeger()])
    } catch (error) {
        if (db != null && !db.isClosed()) {
            try { await db.close() } catch (_) {}
        }
        release(null)
        if (!req.cancelled) res.status(503)
        return
    }
    local us = GLib.get_monotonic_time() - started
    release(db)
    if (req.cancelled) return
    res.header("Cache-Control", "no-store")
    res.header("Server-Timing", "db;dur=" + format("%.3f", us / 1000.0))
    if (book == null) return res.status(404)
    res.json(book)
})
app.run(env("BOOKS_PORT", "18081").tointeger())
