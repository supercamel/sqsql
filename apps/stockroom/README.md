# Stockroom

Keep a small inventory on your desktop. The GTK 4 window edits a local SQLite database through sqsql. An optional Squeeze dashboard shares three totals with other applications on the same computer. Everything runs on GTK's GLib event loop.

![Stockroom inventory with five items and the local dashboard enabled](stockroom.png)

## Try the demo

Use SQGI 0.3.23 or newer, GTK 4, SQLite, and the [sqsql](https://sqsql.readthedocs.io/en/latest/start/install/) and [Squeeze](https://squeeze.readthedocs.io/en/latest/start/install/) Squirrel modules in the same runtime. From this directory run

~~~sh
sqgi main.nut --demo --dashboard
~~~

Open the printed loopback address. The demo starts with five items, 45 units and one empty item. Click **+** beside a row and refresh the browser to see 46 units. Open `/summary` for JSON. Click **Stop sharing** to close the listener. The demo creates a temporary database and deletes it on normal exit.

Run `sqgi main.nut` for a persistent inventory with sharing off. Data lives in `stockroom/stock.db` under GLib's user data directory. Use **Reload** after changes from another window. A new item starts with one unit. Reduce it to zero to enable **Remove**. The list supports 100 names with up to 9,999 units each. SQLite's default NOCASE comparison folds ASCII letters.

Sharing is opt-in with the button or `--dashboard`. Anyone on this computer who can reach the listener can see the totals. The page is a snapshot of the last successful operation in this window. The listener serves the page, its stylesheet and a read-only JSON endpoint. It has no route for stock names or edits. Keep it on loopback.

![The read-only browser dashboard with counts for units, items and empty items](dashboard.png)

## Work from source

On Linux with sibling sqsql and squeeze checkouts, you can stage the modules for one shell without changing system packages. Install SQLite and `g-ir-compiler` for the source bindings. Run these commands from `sqsql/apps/stockroom`.

~~~sh
modules=$(mktemp -d)
mkdir -p "$modules/sqsql/sqsql" "$modules/squeeze/src"
cp ../../sqsql.nut "$modules/sqsql/"
cp ../../sqsql/*.nut ../../sqsql/*.gir "$modules/sqsql/sqsql/"
cp ../../../squeeze/squeeze.nut "$modules/squeeze/"
cp ../../../squeeze/src/*.nut "$modules/squeeze/src/"
export SQGI_APP_SHARE="$modules"
~~~

For a packaged run start a new shell so the launcher controls the module directory. An older `sqgicheck` may report SQGI110 for an installed module even when it loads. Use the SQGI checkout's rebuilt checker for installed module lookup.

## Check a change

~~~sh
sqgicheck --summary main.nut test.nut smoke.nut
sqgi test.nut
sqgi smoke.nut
~~~

Both tests are headless and use temporary data. `test.nut` checks validation, persistence, transactions and stale edits. `smoke.nut` requires the Soup 3 typelib for its HTTP client. It runs a real loopback server, checks the HTML and CSS, rejects a write and verifies that the next request sees updated totals.

## Package

Use [sqgipkg3 with sqsql](https://sqsql.readthedocs.io/en/latest/guides/packaging/). For Windows change both platform arguments to `windows`. Read `sqgipkg-build.json` in the output directory for the artifact path.

~~~sh
sqgipkg3 check -p linux -a x86_64 --json
sqgipkg3 build -p linux -a x86_64
~~~

Run the AppImage or `Stockroom.exe` with `--demo --dashboard` away from the checkout. Verify a count change and the loopback page. This exercises packaged worker discovery and the SQLite binding together.
