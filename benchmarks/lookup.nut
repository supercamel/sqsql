// Warm single-connection timings with the same fixture as BenchmarkLookup.
local GLib = import("GLib")
local sql = import("sqsql.nut")
local opt = {
    driver = "postgres", user = GLib.getenv("PGUSER"), database = GLib.getenv("PGDATABASE"),
    socket = (GLib.getenv("PGHOST") || "/var/run/postgresql") + "/.s.PGSQL." + (GLib.getenv("PGPORT") || "5432"),
    password = GLib.getenv("PGPASSWORD") || "", timeout = 3
}
local query = "SELECT id, title, year FROM public.books WHERE id = $1::integer"
local n = vargv.len() ? vargv[0].tointeger() : 4000
assert(n > 0)
local function check(row) {
    assert(row.id == 42 && row.title == "Dune" && row.year == 1965)
}

sql.withConnection(opt, function(db) {
    for (local i = 0; i < 100; ++i) check(db.one(query, [42]))
    local start = GLib.get_monotonic_time()
    for (local i = 0; i < n; ++i) check(db.one(query, [42]))
    print(format("sync %.2f us/query\n", (GLib.get_monotonic_time() - start) * 1.0 / n))
})

local loop = GLib.MainLoop.new(null, false), failure = null
sql.withConnectionAsync(opt, async function(db) {
    for (local i = 0; i < 100; ++i) check(await db.one(query, [42]))
    local start = GLib.get_monotonic_time()
    for (local i = 0; i < n; ++i) check(await db.one(query, [42]))
    print(format("async %.2f us/query\n", (GLib.get_monotonic_time() - start) * 1.0 / n))
}).then(function(_) { loop.quit() }).catch(function(e) {
    failure = e
    loop.quit()
})
loop.run()
if (failure != null) throw failure
