# Package an app with sqgipkg3

Build a small SQLite program as a Linux AppImage or a portable Windows folder. Both builds print **Dune (1965)**. The manifest belongs to the application that imports sqsql.

## 1. Run the program locally

Use SQGI **0.3.17 or later** with `sqgipkg3`. [Install sqsql with Ooblerg](../start/install.md#install-with-ooblerg) on the build machine. If you have several SQGI installations, use `sqgi` and `sqgipkg3` from the same prefix.

From a checkout, enter `examples/package/`. For a new project, save the two files on this page in an empty directory. Run all commands from that directory so a local `sqsql.nut` cannot hide the installed module.

[examples/package/main.nut](../../examples/package/main.nut)

~~~sh
sqgi --version
sqgi main.nut
~~~

If the import fails, check for `sqsql/sqsql.nut` under `import("system").paths.modules`. The [installation check](../start/install.md#install-with-ooblerg) also tests the SQLite binding.

## 2. Declare the module and runtime files

[examples/package/sqgipkg.json](../../examples/package/sqgipkg.json)

List `sqsql` in both `modules` and each target's `packages` so the build includes the scripts and native files.

| Manifest setting | What it supplies |
|---|---|
| `modules` | The installed Squirrel module on the build machine. Use the name without `.nut`. The packager compiles the whole tree, including the drivers and SQLite worker. |
| `targets.linux.packages` and `targets.windows.packages` | The matching Ooblerg package for each target. It supplies the `SqsqlSQLite` typelib. Windows also gets the SQLite DLL and `SqsqlRandom` binding. |
| `targets.linux.deb_packages` | The Ubuntu `libsqlite3-0` package supplies `libsqlite3.so.0` inside the AppImage. |

For an existing app, merge these entries into its manifest and keep its own `name`, `id` and `entry`. Install the module before running `explain`. The target package download happens later.

## 3. Build and run

Choose a target. In the `explain` output, check that `modules` includes `sqsql` and that the architecture and output directory match your target. The first build downloads runtime dependencies. See the [SQGI desktop packaging guide](https://sqgi.readthedocs.io/en/latest/packaging/desktop/) for build prerequisites.

### Linux x86-64

Build on Linux.

~~~sh
sqgipkg3 explain -p linux -a x86_64 --json
sqgipkg3 check -p linux -a x86_64
sqgipkg3 build -p linux -a x86_64
./dist-linux-x86_64/BookDemo.AppImage
~~~

If FUSE is unavailable, run `./dist-linux-x86_64/BookDemo.AppImage --appimage-extract-and-run`.

### Windows x64

~~~sh
sqgipkg3 explain -p windows -a x86_64 --json
sqgipkg3 check -p windows -a x86_64
sqgipkg3 build -p windows -a x86_64
~~~

Keep the whole `dist-windows-x86_64/BookDemo/` directory together. Launch it from PowerShell to see the output.

~~~powershell
.\dist-windows-x86_64\BookDemo\BookDemo.exe
~~~

## 4. Check the packaged application

Copy the AppImage or Windows folder outside the project. Run it from a different working directory and check for `Dune (1965)`. If the source program works but the build cannot load `SqsqlSQLite`, check the target's `packages` and rebuild. If the catalog predates sqsql, add `--refresh` to the build command.

For a persistent database, use an absolute path under a writable user data directory. For async SQLite, also run a query that starts the worker. The [packaged Squeeze example](squeeze.md#package-the-server) shows how to find its script and interpreter on both platforms.
