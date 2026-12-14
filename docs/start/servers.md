# Connect to a server

Use this read-only check to confirm that the driver can connect, authenticate and bind a parameter. It prints `Dune` and needs no application tables.

## 1. Select a driver

| Server | `driver` | Default port | Example expression |
|---|---|---:|---|
| MySQL | `mysql` | 3306 | `SELECT ? AS title` |
| MariaDB | `mariadb` | 3306 | `SELECT ? AS title` |
| PostgreSQL | `postgres` or `postgresql` | 5432 | `SELECT $1::text AS title` |

The example uses the following environment variables for convenience. Applications can supply the same values directly in the [connection options table](../reference/connections.md#server-options).

## 2. Set up the example

Set `BOOKS_PASSWORD` in your process environment. Use an empty string for passwordless logins. Replace the other sample values with your server settings. If the server uses a private CA, set `BOOKS_CA` to the path of its PEM file. Leave `BOOKS_CA` and `BOOKS_SOCKET` unset for ordinary TCP with system trust.

### Windows PowerShell

~~~powershell
$env:BOOKS_DRIVER = "postgres"
$env:BOOKS_HOST = "db.example.com"
$env:BOOKS_USER = "reader"
$env:BOOKS_DATABASE = "library"
sqgi examples/server.nut
~~~

### Linux shell

~~~sh
export BOOKS_DRIVER=mysql
export BOOKS_HOST=db.example.com
export BOOKS_USER=reader
export BOOKS_DATABASE=library
sqgi examples/server.nut
~~~

For a MariaDB server, set `BOOKS_DRIVER` to `mariadb`. Set `BOOKS_PORT` if your server uses a different port.

[examples/server.nut](../../examples/server.nut)

## 3. Choose the transport

**TCP on Linux or Windows.** sqsql requests TLS by default. Gio checks the certificate for the configured `host` using system trust or your CA file. Use the name on the server certificate. A failed TLS negotiation stops login.

**Unix socket on Linux.** Set `BOOKS_SOCKET` to the full socket filename, including `.s.PGSQL.5432` for a PostgreSQL server on its usual port. Leave `BOOKS_CA` unset. The client assumes a trusted local socket and defaults to `tls = false`. This example still reads `BOOKS_HOST`, so set it to `localhost`.

To try the project's [local test databases](../contributing/testing.md#local-servers) instead of an existing server, run these commands from the repository root on Linux.

~~~sh
./test-databases.sh up
BOOKS_DRIVER=mariadb BOOKS_HOST=localhost BOOKS_DATABASE=sqsql \
  BOOKS_USER=sqsql BOOKS_PASSWORD=sqsql_test \
  BOOKS_SOCKET=.sqsql-test/mariadb/mysqld.sock sqgi examples/server.nut
~~~

See [driver support](../reference/limits.md) for authentication methods and [connection options](../reference/connections.md#supply-an-open-stream) for an application-owned transport.
