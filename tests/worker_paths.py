"""Exercise a relocated SQLite worker with a relative database and a competing PATH."""
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def main():
    runner = Path(shutil.which(os.environ.get("SQGI", "sqgi"))).resolve()
    with tempfile.TemporaryDirectory(prefix="sqsql worker ") as tmp:
        root = Path(tmp)
        share = root / "build"
        module = share / "sqsql"
        module.mkdir(parents=True)
        shutil.copy2(ROOT / "sqsql.nut", module)
        shutil.copytree(ROOT / "sqsql", module / "sqsql")
        compile_script = root / "compile.nut"
        compile_script.write_text('''
local GLib = import("GLib")
foreach (path in vargv)
    writeclosuretofile(path, compilestring(GLib.file_get_contents(path), path))
''')
        names = [p.relative_to(share).as_posix() for p in module.rglob("*.nut")]
        subprocess.run([runner, compile_script, *names], cwd=share, check=True, timeout=30)
        app = share.rename(root / "relocated app")
        entry = root / "query.nut"
        entry.write_text('''
local sql = import("sqsql.nut"), GLib = import("GLib")
local cwd = GLib.get_current_dir(), loop = GLib.MainLoop.new(null, false)
local error = null
sql.withConnectionAsync({driver="sqlite", database="relative file.db"}, async function(db) {
    await db.execute("CREATE TABLE books AS SELECT 'Dune' AS title")
}).then(function(_) { loop.quit() }).catch(function(e) { error = e; loop.quit() })
loop.run()
if (error != null) throw error
assert(GLib.get_current_dir() == cwd)
''')
        for override in ([False, True] if os.name == "posix" else [False]):
            cwd = root / ("with override" if override else "normal")
            (cwd / "sqsql/sqsql").mkdir(parents=True)
            for name in ["sqlite-worker.nut", "sqlite.nut", "sqsql/sqsql/sqlite-worker.nut",
                         "sqsql/sqsql/sqlite-async.nut", "sqsql/sqsql/wire.nut"]:
                (cwd / name).write_text('throw "wrong sibling"')
            env = dict(os.environ, SQGI_APP_SHARE=str(app), PATH=str(cwd) + os.pathsep + os.environ["PATH"])
            env.pop("SQSQL_SQGI", None)
            if os.name == "posix":
                decoy = cwd / "sqgi"
                decoy.write_text("#!/bin/sh\nexit 42\n")
                decoy.chmod(0o755)
            if override:
                wrapper = cwd / "custom runner"
                wrapper.write_text('#!/bin/sh\necho "$1" > selected\nexec "$REAL_RUNNER" "$@"\n')
                wrapper.chmod(0o755)
                env.update(SQSQL_SQGI=str(wrapper), REAL_RUNNER=str(runner))
            subprocess.run([runner, entry], cwd=cwd, env=env, check=True, timeout=30)
            if override:
                assert Path((cwd / "selected").read_text().strip()) == app / "sqsql/sqsql/sqlite-worker.nut"
            database = cwd / "relative file.db"
            assert database.is_file()
            db = sqlite3.connect(database)
            try:
                assert db.execute("SELECT title FROM books").fetchall() == [("Dune",)]
            finally:
                db.close()
    print("PASS relocated SQLite worker and relative database")


if __name__ == "__main__":
    main()
