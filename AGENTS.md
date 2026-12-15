# sqsql development

Read [llms.txt](llms.txt) for the relevant API chapter and [Stockroom](apps/stockroom/README.md) for a complete GTK and Squeeze app. Keep driver behavior consistent with [the support matrix](docs/reference/limits.md).

- Use SQGI Squirrel, GLib and Gio. Use `import` and runtime paths. Keep worker discovery independent of the caller's working directory and installation prefix.
- Bind values and use transaction handles inside callbacks. Test sync and async paths, error cleanup and a subsequent successful operation. Use separate temporary SQLite files for persistence tests.
- From the repository root run `sqgi tests/run.nut`, `sqgi tests/sqlite.nut` and `sqgi tests/async.nut`. For worker changes run `python3 tests/worker_paths.py`. See [testing](docs/contributing/testing.md) for optional live databases.
- Run `python3 -m mkdocs build --strict` and `python3 tests/docs.py` for docs. The build embeds scripts from `examples/` and creates `llms-full.txt`.
