# Install on Linux or Windows

Use Ooblerg to install sqsql for [SQGI Squirrel](https://github.com/supercamel/sqgi), or keep the source alongside your application. The same `.nut` files run on Linux and Windows x64.

## Install with Ooblerg

On **Windows x64**, install [Ooblerg Package Manager](https://ooblerg.xyz/downloads/OoblergSetup.exe), refresh the catalog and select **sqsql** with its dependencies. Open a new PowerShell window. The package provides the SQLite DLL, precompiled bindings and async worker.

On **Linux**, install `sqsql` and `sqgi` from the [x86-64](https://ooblerg.xyz/x86_64-linux-gnu/v1/index.json) or [ARM64](https://ooblerg.xyz/aarch64-linux-gnu/v1/index.json) catalog into the same prefix. Use the distribution's SQLite, GLib, Gio and TLS runtime libraries. For an extracted installation outside `/usr`, point SQGI at its module and typelib directories. Replace the sample path with your extracted `usr` directory.

~~~sh
prefix=/opt/ooblerg/usr
export PATH="$prefix/bin:$PATH"
export SQGI_APP_SHARE="$prefix/share/sqgi"
export GI_TYPELIB_PATH="$prefix/lib/girepository-1.0${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
~~~

On either platform, save this as `check.nut` in an empty directory and run `sqgi check.nut`. It prints the SQLite version.

~~~squirrel
local sql = import("sqsql.nut")
sql.withConnection({driver = "sqlite"}, function(db) {
    print(db.scalar("SELECT sqlite_version()") + "\n")
})
~~~

SQGI 0.3.17 and later look up `share/sqgi/sqsql/sqsql.nut` under the installation prefix. A local file with the same name takes precedence. Installed examples live in `share/doc/sqsql/examples/`. The package already contains compiled typelibs, so you can skip the source setup below.

With the module installed, [package an application with sqgipkg3](../guides/packaging.md) or [serve an async query from Squeeze](../guides/squeeze.md).

## Install from source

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

In `main.nut`, write `local sql = import("sqsql.nut")`. The scripts directly under `examples/` use `../sqsql.nut` because they live one directory deeper. You can run them without a package manager or database command-line client. The applications in `examples/package/` and `examples/squeeze/` use installed modules.

## Choose the runtime dependencies

| Feature | Linux | Windows x64 |
|---|---|---|
| All drivers | SQGI, GLib and Gio | SQGI with matching GLib and Gio DLLs and typelibs |
| TCP with TLS | Gio TLS backend and trusted CAs | Gio TLS backend and trusted CAs |
| SQLite 3.37 or newer | `libsqlite3.so.0` | MSYS2 `libsqlite3-0.dll` on the DLL search path |
| PostgreSQL SCRAM | Gio reads `/dev/urandom` | Windows BCrypt via the bundled `SqsqlRandom` binding |
| Async SQLite | `sqgi` on the executable search path | `sqgi.exe` on the executable search path |

For async SQLite, SQGI 0.3.23 and later use the running Linux or Windows interpreter. Set `SQSQL_SQGI` to a compatible executable's full path to override it or supply a runner in an embedded host. Older source installations fall back to the script's source name and `sqgi` on `PATH`. For packaged async SQLite, use an updated sqsql module and a bundled runtime with both path properties. The worker inherits the application environment and needs the same SQLite and GI libraries.

## Prepare the GI metadata

Source installations use GIRepository 2.0 for SQLite on both platforms and for SCRAM on Windows. The first time sqsql loads either binding, it looks for a compiled `.typelib` beside the corresponding `.gir`. If necessary, it runs `g-ir-compiler` and stores the result in the GLib user cache. Have the GLib 2.0 GIR available and put the compiler on `PATH`.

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
