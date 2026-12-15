# Stockroom development

- Keep GTK state in `main.nut`. Use `store.nut` for parameterized database operations and aggregate counts. Publish snapshots after commit and handle async failure before enabling controls.
- Pass integer totals alone to `dashboard.nut`. Keep the listener optional, loopback-only and read-only. Preserve the browser policy. Check that no item name appears in the HTML or JSON.
- Follow the README for modules. Run `sqgicheck main.nut test.nut smoke.nut`, `sqgi test.nut` and `sqgi smoke.nut`. For UI changes use `sqgi main.nut --demo --dashboard`, edit a count, refresh the dashboard and close the app.
