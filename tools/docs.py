"""Embed the runnable examples and highlight SQGI Squirrel at build time."""
from pathlib import Path
import re

from pygments import highlight
from pygments.formatters import HtmlFormatter
from pygments.lexers.javascript import JavascriptLexer
from pygments.lexer import inherit, words
from pygments.token import Keyword

ROOT = Path(__file__).resolve().parents[1]


class SquirrelLexer(JavascriptLexer):
    tokens = {"root": [(words(("local", "foreach", "in", "clone", "base", "resume", "async", "await"),
                              prefix=r"\b", suffix=r"\b"), Keyword), inherit]}


def on_serve(server, *, config, builder):
    server.watch(str(ROOT / "examples"), builder)
    return server


def on_page_markdown(markdown, *, page, config, **kwargs):
    # The link in the source also works when reading the page on GitHub.
    def embed(match):
        source = ROOT / match[1]
        target = Path(page.file.abs_src_path).parent / match[2]
        if source != target.resolve():
            raise ValueError(f"Example link mismatch in {page.file.src_uri}: {match[0]}")
        link = f"[{match[1]}]({config.repo_url}/blob/main/{match[1]})"
        code = source.read_text(encoding="utf-8").rstrip()
        language = "json" if source.suffix == ".json" else "squirrel"
        return f"{link}\n\n~~~{language}\n{code}\n~~~"

    example = r"^\[(examples/(?:[\w-]+/)*(?:[\w-]+\.nut|sqgipkg\.json))\]\(([^)]+)\)$"
    markdown = re.sub(example, embed, markdown, flags=re.M)
    page.source_markdown = markdown
    return re.sub(r"^~~~squirrel\n(.*?)^~~~$",
                  lambda m: highlight(m[1], SquirrelLexer(), HtmlFormatter(cssclass="codehilite")),
                  markdown, flags=re.M | re.S)
