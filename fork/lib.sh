# Shared setup for the fork scripts. Source it; don't run it.
set -euo pipefail
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The main checkout, wherever these scripts were started from.
ROOT="$(cd "$(git -C "$SCRIPTS" rev-parse --path-format=absolute --git-common-dir)/.." && pwd)"
BRANCH=cxkeys
STATE="${CXKEYS_SYNC_STATE:-$HOME/.local/share/cxkeys-sync}"
# Merges happen here, so they never touch another session's edits in the main checkout.
WT="$STATE/worktree"
# This Mac's own settings: see Setup in fork/README.md.
CONFIG="$HOME/.config/cxkeys/build.env"
# shellcheck disable=SC1090
if [ -f "$CONFIG" ]; then . "$CONFIG"; fi
# Build products and logs. The .keep file stops the scratch cleaner.
OUT="${CXKEYS_OUT:-$STATE/out}"
# An external drive that isn't connected
[ -d "$(dirname "$OUT")" ] || OUT="$STATE/out"
mkdir -p "$STATE" "$OUT"
touch "$OUT/.keep"
# The generated project is ignored by git, but the MacBook Pro only gets files git knows about.
PROJ=ios/HEXMobile.xcodeproj
SCHEME=HEXMobile

say() { printf '\n== %s\n' "$*"; }
die() { echo "$1" >&2; exit "${2:-1}"; }
wt() { git -C "$WT" "$@"; }
# Takes the generated project back out of the index (sync.sh test puts it there for a moment).
unstage_project() { if [ -n "$(wt ls-files -- "$PROJ")" ]; then wt reset --quiet -- "$PROJ"; fi; }
# The build number of the app in folder $1.
number_of() { plutil -extract CFBundleVersion raw "$1/Info.plist"; }
merging() { wt rev-parse -q --verify MERGE_HEAD > /dev/null; }
# Fingerprints of commit $2 in checkout $1. The tested code: everything but fork/ itself, so editing
# these scripts doesn't ask for a new test run. The app: without the tests too, so a fixed test
# doesn't ask for a new phone build.
tested_tree() { git -C "$1" ls-tree -r "$2" | grep -v "$(printf '\t')fork/" | shasum -a 256 | cut -c1-40; }
app_tree() { git -C "$1" ls-tree -r "$2" | grep -vE "$(printf '\t')(fork/|ios/[A-Za-z]+Tests/)" | shasum -a 256 | cut -c1-40; }
