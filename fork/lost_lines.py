#!/usr/bin/env python3
"""After a merge, list lines one side added (or removed) that the result doesn't honour.

Usage: lost_lines.py REPO FORK_COMMIT UPSTREAM_COMMIT   (the result is REPO's working tree)

Git keeps every hunk it merges by itself, so a clean merge prints nothing. What shows up is what a
hand-resolved conflict dropped or brought back: either a mistake, or a line both sides changed.
Exit codes: 0 nothing, 3 lines to look at.
"""
import subprocess
import sys
from collections import Counter
from pathlib import Path

repo, fork, upstream = Path(sys.argv[1]), sys.argv[2], sys.argv[3]


def git(*args: str) -> str:
    run = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, check=True)
    return run.stdout.decode("utf-8", "replace")


def changes(base: str, side: str) -> dict[str, tuple[Counter, Counter]]:
    """Per file: the lines `side` added to and removed from `base`, without their indentation."""
    files: dict[str, tuple[Counter, Counter]] = {}
    old = path = None
    in_hunk = False
    for line in git("diff", "--no-color", "--no-ext-diff", "--no-renames", "-U0", base, side).split("\n"):
        if line.startswith("diff --git "):
            in_hunk = False
        elif line.startswith("@@"):
            in_hunk = True
        elif not in_hunk and line.startswith("--- "):
            old = line[4:].strip('"\t')
        elif not in_hunk and line.startswith("+++ "):
            new = line[4:].strip('"\t')
            path = (old if new == "/dev/null" else new)[2:]
            files[path] = (Counter(), Counter())
        elif in_hunk and path and line[:1] in "+-" and line:
            text = line[1:].strip()
            # Braces and blank lines say nothing about which change they belong to.
            if sum(c.isalnum() for c in text) >= 4:
                files[path][0 if line[0] == "+" else 1][text] += 1
    return files


def lines(text: str) -> Counter:
    return Counter(line.strip() for line in text.split("\n"))


base = git("merge-base", fork, upstream).strip()
sides = {"CXKeys": changes(base, fork), "Hex": changes(base, upstream)}
count = 0
for name, other in (("CXKeys", "Hex"), ("Hex", "CXKeys")):
    for path, (added, removed) in sorted(sides[name].items()):
        target = repo / path
        result = lines(target.read_text("utf-8", "replace")) if target.is_file() else Counter()
        other_added, other_removed = sides[other].get(path, (Counter(), Counter()))
        for text in added:
            if result[text] == 0:
                count += 1
                why = " (the other side removed it)" if other_removed[text] else ""
                print(f"{name} line gone from {path}{why}\n    {text[:200]}")
        in_base = None
        for text in removed:
            if added[text] or other_added[text] or not result[text]:
                continue
            if in_base is None:
                shown = subprocess.run(["git", "-C", str(repo), "show", f"{base}:{path}"], capture_output=True)
                in_base = lines(shown.stdout.decode("utf-8", "replace"))
            if result[text] >= in_base[text]:
                count += 1
                print(f"line {name} had removed is back in {path}\n    {text[:200]}")
if count:
    print(f"\n{count} to look at.")
sys.exit(3 if count else 0)
