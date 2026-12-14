# Run the tests

Run commands from the repository root. Start with the [runtime setup](../start/install.md). The offline protocol tests need no database server. The SQLite tests need the native library. Use SQGI 0.3.23 or later for the worker path test.

## Offline and SQLite tests

~~~sh
sqgicheck --summary sqsql.nut sqsql/*.nut tests/*.nut examples/*.nut
sqgi tests/run.nut
sqgi tests/sqlite.nut
sqgi tests/async.nut
python3 tests/worker_paths.py
~~~

| Suite | What it checks |
|---|---|
| `tests/run.nut` | Authentication, parameter validation, malformed messages, login and response truncation at every byte boundary, rollback failures and stream cleanup |
| `tests/sqlite.nut` | Memory and file databases, competing writers, deferred constraint failures and handle cleanup |
| `tests/async.nut` | Async SQLite, incomplete Gio streams and a lock that only the main loop can release |
| `tests/worker_paths.py` | Relocated bytecode, conflicting local scripts, a relative SQLite file, and on Linux an explicit interpreter override and a competing executable on `PATH` |
| `tests/live.nut` | All three servers, prepared statements, large results, error recovery, rollback and cancellation in sync and async code |

SQLite and live tests share value checks for signed integer boundaries, SQL NULL positions, repeated column names and placeholders in literals. Shared async tests also exercise overlapping operations, transaction cancellation and expired handles.

## Packaged worker

After [building BookServer](../guides/squeeze.md#package-the-server), run the
following on Linux. Supply either artifact or both. The Windows check needs
Wine and uses a temporary prefix. The test starts the server outside the
project with competing script and executable names, then checks both routes
sequentially and concurrently.

~~~sh
python3 tests/book_server.py examples/squeeze/dist-linux-x86_64/BookServer.AppImage \
    examples/squeeze/dist-windows-x86_64/BookServer/BookServer.exe
~~~

## Local servers

On Linux use a local Docker Engine and Compose v2. The [test script](https://github.com/supercamel/sqsql/blob/main/test-databases.sh) creates a development stack with MySQL 8.4, MariaDB 11.4 and PostgreSQL 16. The normal stack has networking disabled and exposes Unix sockets under `.sqsql-test/`.

~~~sh
./test-databases.sh up
sqgi tests/live.nut
~~~

The database and user are both `sqsql`. The disposable account password is `sqsql_test`. The live tests use temporary tables. Run `./test-databases.sh test` to start the servers if necessary and run the live suite together. Set `SQGI` to choose an alternative runtime for the script.

| Server | Socket relative to the checkout |
|---|---|
| MySQL | `.sqsql-test/mysql/mysqld.sock` |
| MariaDB | `.sqsql-test/mariadb/mysqld.sock` |
| PostgreSQL | `.sqsql-test/postgres/.s.PGSQL.5432` |

!!! warning "Removing the stack deletes its data"
    Run `./test-databases.sh down` only when you are finished with the development databases. It removes their containers and volumes.

## TLS and Wine

These modes require OpenSSL and a version of Docker Compose supporting `!override`. Each starts a separate project on loopback ports 13306, 13307 and 15432. Run one mode at a time.

~~~sh
./test-databases.sh tls
SQGI_WINDOWS=/path/to/sqgi.exe ./test-databases.sh wine
~~~

The TLS mode runs the Linux live suite. Wine mode runs the offline, SQLite, async and live suites with Windows SQGI. Configure the Windows runtime's DLLs, typelibs and Gio TLS module in the Wine prefix or via `WINEPATH`, `GI_TYPELIB_PATH` and `GIO_MODULE_DIR`. Set `WINE` to the launcher path if it differs from `wine`.

The tests check certificate rejection before and after a connection with the temporary trusted CA. The script removes the temporary containers, volumes and certificates on exit. It leaves the Unix socket stack running.

## Tested versions

The development runs used SQGI 0.3.2 and 0.3.16 on Linux, and Windows x64 SQGI 0.3.19 under Wine 9.0. They exercised SQLite 3.45.1 on Linux and 3.53.1 on Windows, MySQL 8.4.13, MariaDB 11.4.14 and PostgreSQL 16.16.

For changes to examples or guides, also [build and check the docs](docs.md).
