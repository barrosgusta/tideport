# SPDX-License-Identifier: MIT
"""Check tracked Markdown links and squash PR conventions offline, from the repo root."""

import os
from pathlib import Path
import posixpath
import re
import subprocess
import sys
from urllib.parse import unquote, urlsplit

TYPE = r"(?:feat|fix|perf|refactor|docs|test|build|ci|chore)"
SLUG = r"[a-z0-9]+(?:-[a-z0-9]+)*"
BRANCH = re.compile(rf"{TYPE}/{SLUG}|release/\d+\.\d+\.\d+(?:-beta\.[1-9]\d*)?")
TITLE = re.compile(rf"{TYPE}(?:\({SLUG}\))?!?: [a-z](?:.*[^\s.])?")
LINK = re.compile(r"""\]\(\s*<?([^>\s)]+)|\b(?:href|src|srcset)=["']([^"']+)["']""")


def pr_errors(branch, title):
    if not BRANCH.fullmatch(branch) and not branch.startswith("dependabot/"):
        yield f"Use a branch like fix/sidebar-width. Got {branch!r}"
    if not TITLE.fullmatch(title):
        yield f"Use a title like 'fix(layout): constrain the sidebar'. Got {title!r}"


def link_errors(document, markdown, paths):
    fenced = False
    for number, line in enumerate(markdown.splitlines(), 1):
        if line.lstrip().startswith(("```", "~~~")):
            fenced = not fenced
            continue
        if fenced:
            continue
        for match in LINK.finditer(re.sub(r"`[^`]*`", "", line)):
            target = match[1] or match[2]
            url = urlsplit(target)
            if url.scheme or url.netloc or not url.path:
                continue
            path = posixpath.normpath(posixpath.join(posixpath.dirname(document), unquote(url.path)))
            if path not in paths:
                yield f"{document}:{number} missing tracked path {target!r}"


def problems():
    if os.getenv("GITHUB_HEAD_REF"):
        yield from pr_errors(os.environ["GITHUB_HEAD_REF"], os.getenv("PR_TITLE", ""))
    files = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")[:-1]
    paths = set(files)
    paths.update(str(parent) for name in files for parent in Path(name).parents)
    for name in files:
        if name.lower().endswith(".md"):
            yield from link_errors(name, Path(name).read_text(encoding="utf-8"), paths)


if __name__ == "__main__":
    failures = list(problems())
    if failures:
        sys.exit("\n".join(failures))
    print("Documentation and applicable PR checks passed.")
