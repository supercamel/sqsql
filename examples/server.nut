local sql = import("../sqsql.nut")
local GLib = import("GLib")

local options = {
    driver = GLib.getenv("BOOKS_DRIVER"),
    user = GLib.getenv("BOOKS_USER"),
    password = GLib.getenv("BOOKS_PASSWORD"),
    database = GLib.getenv("BOOKS_DATABASE"),
    host = GLib.getenv("BOOKS_HOST"),
    socket = GLib.getenv("BOOKS_SOCKET"),
    tlsCAFile = GLib.getenv("BOOKS_CA")
}
local port = GLib.getenv("BOOKS_PORT")
if (port != null) options.port <- port.tointeger()

sql.withConnection(options, function(db) {
    local pg = options.driver == "postgres" || options.driver == "postgresql"
    local query = pg ? "SELECT $1::text AS title" : "SELECT ? AS title"
    print(db.one(query, ["Dune"]).title + "\n")
})
