# Install on Linux or Windows

Start with [SQGI Squirrel](https://github.com/supercamel/sqgi) and its GLib and Gio bindings. The same `.nut` files run on Linux and Windows x64. You can import sqsql from a checkout or copy it into your application.

## Get the library

~~~sh
git clone https://github.com/supercamel/sqsql.git
cd sqsql
sqgi --version
~~~

For an existing application, copy `sqsql.nut` and the entire `sqsql/` directory together. Keep the two at the same level. You can leave out the documentation, tests and examples.

~~~text
my-app/
    main.nut
    sqsql.nut
    sqsql/
        ...driver files and GI metadata...
~~~

In `main.nut`, write `local sql = import("sqsql.nut")`. The programs under `examples/` use `../sqsql.nut` because they live one directory deeper. No package manager or database command-line client is required.

## Choose the runtime dependencies

| Feature | Linux | Windows x64 |
|---|---|---|
| All drivers | SQGI, GLib and Gio | SQGI with matching GLib and Gio DLLs and typelibs |
| TCP with TLS | Gio TLS backend and trusted CAs | Gio TLS backend and trusted CAs |
| SQLite 3.37 or newer | `libsqlite3.so.0` | MSYS2 `libsqlite3-0.dll` on the DLL search path |
| PostgreSQL SCRAM | Gio reads `/dev/urandom` | Windows BCrypt via the bundled `SqsqlRandom` binding |
| Async SQLite | `sqgi` on the executable search path | `sqgi.exe` on the executable search path |

For async SQLite you can set `SQSQL_SQGI` to the full path of the SQGI executable. The worker inherits the application environment and needs the same SQLite and GI libraries.

## Prepare the GI metadata

SQLite on both platforms and SCRAM on Windows need GIRepository 2.0. The first time sqsql loads either binding, it looks for a compiled `.typelib` beside the corresponding `.gir`. If necessary, it runs `g-ir-compiler` and stores the result in the GLib user cache. Have the GLib 2.0 GIR available and put the compiler on `PATH`.

To distribute an app without the compiler, build the metadata once on the target platform. Run the appropriate commands from the repository root and ship the resulting files in `sqsql/`.

### Windows x64

Use PowerShell with the matching MSYS2 runtime on `PATH`. Run each line for the feature you need.

~~~powershell
g-ir-compiler sqsql/SqsqlSQLite-1.0.gir -l libsqlite3-0.dll -l libglib-2.0-0.dll -o sqsql/SqsqlSQLite-1.0.typelib
g-ir-compiler sqsql/SqsqlRandom-1.0.gir -o sqsql/SqsqlRandom-1.0.typelib
~~~

### Linux

Only SQLite needs a generated typelib on Linux.

~~~sh
g-ir-compiler sqsql/SqsqlSQLite-1.0.gir -l libsqlite3.so.0 -l libglib-2.0.so.0 -o sqsql/SqsqlSQLite-1.0.typelib
~~~

!!! warning "Keep platform builds separate"
    Typelibs name shared libraries. A Linux SQLite typelib points at `.so` files and a Windows one points at DLLs. Build each from the same GIR source in its own distribution directory.

## Check the installation

From the checkout, run the two commands below. They use SQLite in memory and print `Dune (1965)` and `Dune` respectively. The second command also checks that the worker can start.

~~~sh
sqgi examples/first-query.nut
sqgi examples/async.nut
~~~

If you only need a server driver, go directly to [Connect to a server](servers.md). See [Troubleshooting](../guides/troubleshooting.md) for missing libraries and metadata.
