"""Run the packaged BookServer from an unrelated directory on Linux or under Wine."""
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


def check_requests(port):
    def request(slug):
        client = HTTPConnection("127.0.0.1", port, timeout=20)
        try:
            client.request("GET", "/books/" + slug)
            response = client.getresponse()
            body = response.read()
            if slug == "dune":
                assert response.status == 200 and json.loads(body) == {"title": "Dune"}, (response.status, body)
            else:
                assert response.status == 404 and body == b"", (response.status, body)
        finally:
            client.close()

    pair = ["dune", "missing"]
    for slug in pair:
        request(slug)
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(request, pair * 6))


def run(artifact):
    with tempfile.TemporaryDirectory(prefix="BookServer test ") as tmp:
        cwd = Path(tmp)
        nested = cwd / "sqsql/sqsql"
        nested.mkdir(parents=True)
        for script in (nested / "sqlite-worker.nut", cwd / "sqlite.nut"):
            script.write_text('throw "wrong sibling"')
        decoy = cwd / "sqgi"
        decoy.write_text("#!/bin/sh\nexit 42\n")
        decoy.chmod(0o755)
        env = dict(os.environ, PATH=tmp + os.pathsep + os.environ["PATH"],
                   XDG_DATA_HOME=str(cwd / "data"), XDG_CACHE_HOME=str(cwd / "cache"))
        for key in ("SQGI", "SQGI_APPDIR", "SQGI_APP_SHARE", "SQSQL_SQGI"):
            env.pop(key, None)
        wine = artifact.suffix.lower() == ".exe"
        if wine:
            env.update(WINEPREFIX=str(cwd / "wine"), WINEDEBUG="-all")
        command = ["wine", artifact] if wine else [artifact]
        log = cwd / "server.log"
        with log.open("wb") as output:
            proc = subprocess.Popen(command, cwd=cwd, env=env, stdout=output, stderr=output)
            try:
                deadline = time.monotonic() + 60
                while proc.poll() is None and time.monotonic() < deadline:
                    match = re.search(rb"http://127\.0\.0\.1:(\d+)/books/dune", log.read_bytes())
                    if match:
                        check_requests(int(match[1]))
                        print("PASS serial and concurrent BookServer requests", artifact)
                        return
                    time.sleep(0.1)
                raise RuntimeError(log.read_text(errors="replace"))
            finally:
                if wine:
                    # Only this test's private Wine prefix contains the launcher and its children.
                    subprocess.run(["wineserver", "-k"], env=env, timeout=10)
                if proc.poll() is None:
                    proc.terminate()
                proc.wait(timeout=10)


if __name__ == "__main__":
    if len(sys.argv) < 2 or not sys.platform.startswith("linux"):
        sys.exit("Usage on Linux: python3 tests/book_server.py BookServer.AppImage [BookServer.exe]")
    for name in sys.argv[1:]:
        run(Path(name).resolve(strict=True))
