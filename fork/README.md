# Keeping CXKeys current with Hex

CXKeys is the iPhone keyboard in `ios/`, on top of [Hex](https://github.com/anomalyco/hex). The rest
of the repository is Hex's desktop app, carried along unchanged. A scheduled T3 Code task,
**CXKeys: sync Hex's iPhone releases**, runs the steps below every morning. They also work by hand.

## The steps

| Step | What it does |
| --- | --- |
| `fork/sync.sh check` | Looks for a Hex iPhone release CXKeys doesn't have. Exit 0: none. Exit 10: there is one. Exit 11: none, but the last build still has to go on the phone |
| `fork/sync.sh merge` | Merges it in a separate worktree, runs the quick checks and commits there |
| `fork/sync.sh verify` | The quick checks again, after a conflict or a fix made by hand |
| `fork/sync.sh test` | The full test suite, on the MacBook Pro, or on the mini when the MacBook is busy |
| `fork/build-ios.sh build` | Builds and signs the phone app. Can run beside the tests |
| `fork/sync.sh land` | Moves `cxkeys` to the tested commit and pushes it |
| `fork/build-ios.sh install` | Puts that build on the iPhone Duo |
| `fork/build-ios.sh rollback` | Puts the previous build back |

Exit codes: 0 done, 2 conflicts to resolve, 3 a check or test failed, 4 something moved or is in the
way, 5 the phone can't be reached, 6 the build queues were too long, so nothing ran: run it again.

## What counts as a release

Hex tags a commit `ios-beta-*` when its iPhone app changed and the build goes to its testers. Only
those tags on Hex's `dev` count. Most Hex commits are desktop work and wait until the next tag.

## What keeps it safe

- **Its own worktree** (`~/.local/share/cxkeys-sync/worktree`). A merge never touches another
  session's edits in the main checkout. `land` only fast-forwards, and stops if they overlap.
- **Lost lines** (`lost_lines.py`). After a conflict it lists every line CXKeys or Hex added that the
  result doesn't have, and every removed line that came back. Read each one. When all are right:
  `fork/sync.sh verify --reviewed`.
- **Identity.** Every target must be `com.cx.cxkeys…`, and Hex's app group, URL scheme and team must
  stay out. When Hex changes its entitlements, copy what applies to `ios/CXSigning`.
- **Nothing lands or installs untested.** `land` and `install` compare the code with the last full
  test run and refuse anything else. Fixing only a test needs a new test run but no new build.
- **Rollback.** The build that was on the phone is kept until the one after next.
- `install` also stops when the main checkout has unsaved changes in `ios/`. They may already be on
  the phone, and this build would undo them.

A failed test runs again on its own and has to pass three times out of three, so a timing slip on a
busy Mac doesn't stop a sync and a real failure does.
[known-failures.txt](known-failures.txt) lists tests that may fail, each with its reason.

## Resolving a conflict

Resolve it in the worktree, then run `verify`. `git rerere` replays the same resolution next time.

- Keep the CXKeys feature, and take Hex's fixes and new code around it.
- When both change the same place on the keyboard, CXKeys' version stays in charge and Hex's waits
  until it is off. Example: Hex's *Tools in the bar* only shows while the CXKeys toolbar is off.
- If Hex ships what a CXKeys patch does, say so in the summary. Chris decides whether to drop it.
- Don't commit in the worktree while `test` runs. The generated project is in git's index then.

To make the next merge easier, keep new CXKeys code in its own `CX…` files and hook it into Hex's
files with a line or two.

## Setup

`~/.config/cxkeys/build.env` holds what the scripts need and this public repository shouldn't have:
`CXKEYS_TEAM_ID`, `CXKEYS_DEVICE_UDID` (for xcodebuild), `CXKEYS_DEVICE_COREDEVICE_ID` (for
devicectl), `CXKEYS_ASC_KEY_PATH`, `CXKEYS_ASC_KEY_ID`, `CXKEYS_ASC_ISSUER_ID` and
`CXKEYS_SIMULATOR` (an iPhone Duo simulator). `CXKEYS_OUT` is the folder for logs, results and
builds. Without it they go to `~/.local/share/cxkeys-sync/out`.
