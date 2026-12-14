local GLib = import("GLib")
local S = import("squeeze.nut")
local register = import("app.nut")

// Compiled modules pass a relative script path to the SQLite worker.
local root = GLib.getenv("SQGI_APPDIR")
if (root != null) {
    local system = import("system")
    if (GLib.chdir(system.paths.app_share) != 0) throw "Cannot open the app directory"
    if (system.os.name == "linux")
        GLib.setenv("SQSQL_SQGI", root + "/usr/bin/sqgi", false)
}

local app = S.StandaloneServer().allow_loopback()
register(app)
local port = app.listen(0)
print("http://127.0.0.1:" + port + "/books/dune\n")
stdout.flush()
GLib.MainLoop.new(null, false).run()
