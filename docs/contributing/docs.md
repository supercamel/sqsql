# Build the docs

The handbook uses MkDocs with the Read the Docs theme. The build needs Python and the checkout, including `examples/`. SQGI is only required to run the examples.

## Preview locally

From the repository root, create a virtual environment.

### Linux

~~~sh
python3 -m venv build/docs-env
. build/docs-env/bin/activate
~~~

### Windows PowerShell

~~~powershell
python -m venv build/docs-env
.\build\docs-env\Scripts\Activate.ps1
~~~

### Start the server

~~~sh
python -m pip install -r tools/docs-requirements.txt
python -m mkdocs serve
~~~

Open [the local preview](http://127.0.0.1:8000/). Edits to Markdown and the runnable examples rebuild the site.

## Edit a page

- Add Markdown under `docs/` and list it in the `nav` section of `mkdocs.yml`.
- Use relative Markdown links for other handbook pages. Link to headings by their generated anchors.
- Use a `~~~squirrel` fence for an SQGI snippet. The build hook highlights it locally.
- To embed a runnable program on a page under `docs/guides/`, put `[examples/async.nut](../../examples/async.nut)` on its own line. Both the displayed filename and the relative link must refer to the same file. Edit the program in `examples/`.
- Keep multi-file examples in a subdirectory of `examples/`. Embed each script and its manifest the same way, for example `[examples/package/sqgipkg.json](../../examples/package/sqgipkg.json)`. The hook highlights manifests as JSON.
- The theme override is in `docs-theme/main.html`. The stylesheet, icon and copy button are in `docs/assets/`.

## Check the site

~~~sh
python -m mkdocs build --strict
python tests/docs.py
~~~

The strict build treats warnings as errors. The second command checks the search index, internal links, heading anchors and rendered examples. [Run the programs](testing.md) separately when changing their behavior.

The GitHub Actions documentation workflow runs both checks. The root `.readthedocs.yaml` configures hosted builds when the repository is connected to Read the Docs. Keep generated HTML under `build/docs/` out of version control.
