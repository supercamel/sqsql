# Query a database from Squeeze

Serve `GET /books/dune` from a [Squeeze](https://github.com/supercamel/squeeze) app. The handler binds the URL parameter to a SQLite query, returns a JSON object for a match and sends **404** for an unknown book.

## Run the example

[Install sqsql](../start/install.md#install-with-ooblerg) and the `squeeze` module in the same SQGI installation. Use SQGI 0.3.23 or later for the packaged example. Enter `examples/squeeze/` in the checkout or save the files below together.

- **With the Squeeze CLI**, run `squeeze run app.nut --port 8080`. The CLI supplies the server and main loop. Only `app.nut` is needed.
- **With the modules alone**, run `sqgi main.nut`. This starts a standalone server on a free loopback port and prints the full URL. Use that port in the commands below. This also works if the `squeeze` launcher uses a different SQGI installation.

In another terminal, try both requests. On Windows use `curl.exe`.

~~~sh
curl -i http://127.0.0.1:8080/books/dune
curl -i http://127.0.0.1:8080/books/missing
~~~

The first request returns **200** with `{"title":"Dune"}`. The second returns **404** with an empty body. Stop the server with Ctrl+C.

## Register the route

[examples/squeeze/app.nut](../../examples/squeeze/app.nut)

The registration function prepares the demo table before the server listens. It stores `sqsql-books/books.db` under GLib's user data directory. Each request opens its own connection to that file. With the default `:memory:` database, a fresh connection would have no `books` table.

To use the route in an existing Squeeze app, import the registration function and call it once before listening.

~~~squirrel
local registerBooks = import("app.nut")
registerBooks(app)
~~~

- `public = true` makes the demo readable without a login. `bodyBytes = 0` rejects a request body. The output schema limits the JSON response to `title`.
- `req.params.slug` travels in the parameter array. [`one`](queries.md#read-a-value-or-a-row) returns a row or `null`, so a database failure stays distinct from a missing book.
- `withConnectionAsync` closes the connection on success or error. The handler checks `req.cancelled` after the wait, before writing the response.

!!! tip "Keep concurrent requests independent"
    A connection accepts one operation at a time. Sharing a single connection between overlapping handlers can raise `connection is busy`. This example starts one SQLite worker per request. For a busy service, limit concurrent lookups or reuse a bounded set of connections with one handler per connection. See [async queries and cancellation](async.md).

## Start a standalone server

[examples/squeeze/main.nut](../../examples/squeeze/main.nut)

`StandaloneServer().allow_loopback()` sets the host policy and `listen(0)` asks the system for a free port. An application that already runs a GLib or GTK loop can register the routes and start the listener on that loop.

The example uses a local standalone process. Before moving it to managed Squeeze workers, check the worker's file access and ability to start a child process. [Async SQLite](async.md#how-the-drivers-run) needs both for this file-backed example.

## Package the server

[examples/squeeze/sqgipkg.json](../../examples/squeeze/sqgipkg.json)

The entry point is `main.nut`. Its literal import brings in `app.nut`. List both installed libraries in `modules` and include the SQLite runtime files as in [Package an app with sqgipkg3](packaging.md). This plain HTTP example uses Squeeze's Squirrel module and Gio.

From `examples/squeeze/`, choose a build and run the resulting program.

### Linux x86-64

~~~sh
sqgipkg3 check -p linux -a x86_64
sqgipkg3 build -p linux -a x86_64
./dist-linux-x86_64/BookServer.AppImage
~~~

### Windows x64

~~~powershell
sqgipkg3 check -p windows -a x86_64
sqgipkg3 build -p windows -a x86_64
.\dist-windows-x86_64\BookServer\BookServer.exe
~~~

Launch the package from another directory and open the printed URL. The first request starts the SQLite worker. Try `/books/missing` as well. It should return **404**.

The build machine needs the updated sqsql scripts under `import("system").paths.modules`. The **bundled interpreter** also needs SQGI 0.3.23 or later. If the default prebuilt runtime is older, use the updated `sqgipkg3` and add a top-level `"runtime": { "source": "/path/to/sqgi" }` entry pointing to a checkout with the new runtime paths.

sqsql captures the directory of `sqlite-async.nut` during import and launches its sibling with the running interpreter. Relative database paths remain relative to the launch directory. Set `SQSQL_SQGI` only to select a different compatible interpreter explicitly.

## Use a database server instead

For an existing `books(slug, title)` table, set the `BOOKS_*` variables from [Connect to a server](../start/servers.md) in the environment that starts Squeeze. Replace the directory setup, SQLite options and seeding code in `app.nut` with these [server options](../reference/connections.md#server-options).

~~~squirrel
local options = {
    driver = GLib.getenv("BOOKS_DRIVER"),
    host = GLib.getenv("BOOKS_HOST"),
    database = GLib.getenv("BOOKS_DATABASE"),
    user = GLib.getenv("BOOKS_USER"),
    password = GLib.getenv("BOOKS_PASSWORD"),
    socket = GLib.getenv("BOOKS_SOCKET"),
    tlsCAFile = GLib.getenv("BOOKS_CA")
}
local port = GLib.getenv("BOOKS_PORT")
if (port != null) options.port <- port.tointeger()
~~~

For PostgreSQL, set `BOOKS_DRIVER=postgres` and use a numbered placeholder inside the async callback.

~~~squirrel
return await db.one("SELECT title FROM books WHERE slug = $1", [req.params.slug])
~~~

For MySQL or MariaDB, set `BOOKS_DRIVER` to `mysql` or `mariadb` and keep the original `?` placeholder. Server drivers use Gio async I/O. TCP connections require a [Gio TLS backend and trusted certificates](../start/install.md#choose-the-runtime-dependencies) by default.
