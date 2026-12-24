#!/usr/bin/env python3
"""Summarise an .xcresult. Exit 0 only on a real pass.

test_summary.py RESULT KNOWN_FAILURES FAILED   The full suite. Writes the tests that failed and
    aren't in KNOWN_FAILURES to FAILED, one Target/Class/test per line. Too few tests is a failure
    with an empty FAILED, because a run that stopped at setup has tested nothing.
test_summary.py --rerun RESULT FAILED          Every test in FAILED must have run and passed.
"""
import json
import subprocess
import sys
from pathlib import Path

MINIMUM = 1400
rerun = sys.argv[1] == "--rerun"
result = sys.argv[2 if rerun else 1]


def tool(what: str) -> dict:
    run = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", what, "--path", result], capture_output=True)
    if run.returncode:
        print(f"No readable result at {result}")
        sys.exit(1)
    return json.loads(run.stdout)


def cases(node: dict, bundle: str = ""):
    """(Target/Class/test, result, runs) for every test case."""
    if node.get("nodeType", "").endswith("test bundle"):
        bundle = node["name"]
    if node.get("nodeType") == "Test Case":
        runs = [c for c in node.get("children", []) if c.get("nodeType") == "Repetition"]
        yield f"{bundle}/{node['nodeIdentifier']}".removesuffix("()"), node.get("result"), len(runs) or 1
        return
    for child in node.get("children", []):
        yield from cases(child, bundle)


ran = [case for root in tool("tests").get("testNodes", []) for case in cases(root)]
count = {kind: sum(r == kind for _, r, _ in ran) for kind in ("Passed", "Failed", "Skipped")}
print(f"{count['Passed']} passed, {count['Failed']} failed, {count['Skipped']} skipped")
bad = [name for name, outcome, _ in ran if outcome not in ("Passed", "Skipped", "Expected Failure")]

if rerun:
    wanted = set(Path(sys.argv[3]).read_text().split())
    passed = {name for name, outcome, runs in ran if outcome == "Passed" and runs >= 3}
    for name in sorted(wanted - passed):
        print(f"  FAILED: {name}")
    sys.exit(1 if wanted - passed else 0)

known = {line.split("#")[0].strip() for line in Path(sys.argv[2]).read_text().splitlines()} - {""}
why = {f"{f.get('targetName')}/{f.get('testIdentifierString', '')}".removesuffix("()"): f.get("failureText", "")
       for f in tool("summary").get("testFailures", [])}
new = []
for name in sorted(bad):
    print(f"  {'known failure' if name in known else 'FAILED'}: {name}: {why.get(name, '')[:200]}")
    if name not in known:
        new.append(name)
usable = count["Passed"] >= MINIMUM
if not usable:
    print(f"  only {count['Passed']} tests passed; a full run has over {MINIMUM}")
Path(sys.argv[3]).write_text("".join(f"{n}\n" for n in new) if usable else "")
sys.exit(1 if new or not usable else 0)
