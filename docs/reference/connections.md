# Connection options

Pass a table as `options` to any [connection function](api.md#open-and-own-a-connection). The driver determines the allowed keys. sqsql rejects unknown options and strings containing NUL in connection settings.

## SQLite options

| Key | Default | Meaning |
|---|---|---|
| `driver` | Required | `"sqlite"` |
| `database` | `":memory:"` | Private memory database or nonempty file path to open or create |
| `timeout` | `15` | Integer seconds to wait for a database lock, from 0 to 2,147,483. Zero returns immediately when locked. |

~~~squirrel
local db = sql.connect({driver = "sqlite", database = "library.db", timeout = 3})
~~~

These are the only SQLite options. Leave out all network keys, including `cancellable`. SQLite always uses the same option names for [synchronous and async sessions](../guides/async.md#how-the-drivers-run).

## Server options

| Key | Default | Meaning |
|---|---|---|
| `driver` | Required | `"mysql"`, `"mariadb"`, `"postgres"` or `"postgresql"` |
| `user` | Required | Nonempty database user name |
| `password` | `""` | Password string |
| `database` | PostgreSQL uses `user`, others use `""` | Initial database |
| `host` | `"localhost"` | Nonempty host name or IP address. Also supplies the TLS identity. |
| `port` | PostgreSQL 5432, others 3306 | Integer TCP port from 1 to 65,535 |
| `socket` | `null` | Linux Unix socket path including the socket filename |
| `tls` | `true` for TCP, `false` for Unix sockets | Require a TLS connection with certificate verification |
| `tlsCAFile` | `null` | Use a PEM file of trusted CAs for this connection. Requires TLS. |
| `timeout` | `15` | Socket timeout in integer seconds from 0 to 4,294,967,295. Zero disables it. |
| `cancellable` | `null` | [Gio.Cancellable](../guides/async.md#cancel-work) shared by network connection and I/O operations |

~~~squirrel
local GLib = import("GLib")
local options = {
    driver = "postgres",
    host = "db.example.com",
    user = "reader",
    database = "library",
    password = GLib.getenv("BOOKS_PASSWORD"),
    timeout = 10
}
~~~

Set the password environment variable before running this fragment. `GLib.getenv` returns `null` for a missing variable, and the password option expects a string.

## Transport and TLS

Use TCP on Windows. On Linux, `socket` selects a Unix socket in place of the TCP destination. A socket connection counts as a trusted local transport for authentication. Choose a path you trust.

For TLS, sqsql uses Gio's TLS backend. It checks the certificate chain against the connection's trust store and verifies the configured host identity, including when a TLS session resumes. Without `tlsCAFile` the connection uses the system trust store. A TLS error stops the login. There is no automatic plaintext fallback.

## Supply an open stream

The `connectStream` and `connectStreamAsync` functions take a connected, raw `Gio.IOStream` as their first argument. Supply the real server host and port for TLS and omit `socket`. Configure any transport timeout on the supplied stream.

| Entry point | Call |
|---|---|
| Synchronous | `local db = sql.connectStream(io, options)` |
| Async | `local db = await sql.connectStreamAsync(io, options)` |

sqsql begins with the database protocol handshake and negotiates TLS when requested. Once login starts, sqsql owns the stream. Login failure closes it. On success close the returned connection to release the stream. If option validation fails before login, the stream is still yours. SQLite does not accept a network stream.
