#!/bin/zsh
# Builds and runs the CXSyncEngine checks (no signing, no iCloud needed).
set -euo pipefail
here=${0:A:h}/..
out=$(mktemp -d "$TMPDIR/cxsync-test.XXXXXX")
trap 'rm -rf "$out"' EXIT
xcrun swiftc -swift-version 6 -o "$out/cxsync-tests" \
  "$here/../HEXMobile/CXSyncEngine.swift" "$here/Tests/main.swift"
[[ -x "$out/cxsync-tests" ]] || { echo "build failed"; exit 1; }
"$out/cxsync-tests"
