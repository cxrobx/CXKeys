# CXKeys for Mac + iCloud sync

A native SwiftUI Mac companion for the CXKeys keyboard's snippets, links, custom commands, vocabulary
and (separate opt-in) saved clips, synced with the iPhone through iCloud's key-value store.

## Files

- `../HEXMobile/CXSyncEngine.swift`: the engine, pure Foundation, compiled by both apps.
- `../HEXMobile/CXSync.swift`: iOS glue. `CXSync.start()` (call once at launch, main actor) and the
  App Group store (`cx.snippets`, `cx.links`, `cx.commands`, `cx.clips`, vocabulary through
  `CustomVocabularySettings.terms`).
- `../HEXMobile/CXSyncSettings.swift`: `CXSyncSettings()`, a native Form page to push from settings.
- `Sources/`: the Mac app. `Tests/main.swift` + `scripts/test.sh`: engine checks.

## iOS integration

The iPhone host starts the sync engine at launch. Both applications use the same iCloud key-value identifier. See [the iPhone guide](../docs/cxkeys.md) for setup.

## Mac build

```sh
cd ios/CXKeysMac
xcodegen generate          # writes CXKeysMac.xcodeproj (git-ignored)
open CXKeysMac.xcodeproj   # sign with the same team as the iPhone host, run
# or unsigned, compile-only:
xcodebuild -project CXKeysMac.xcodeproj -scheme CXKeysMac CODE_SIGNING_ALLOWED=NO build
scripts/test.sh            # engine checks, no iCloud or signing needed
```

Bundle id `com.cx.cxkeys.mac`, sandboxed, macOS 14+. `CXKeysMac.entitlements` already carries the
KVS identifier, so iCloud on the Mac needs automatic signing (a provisioning profile with iCloud
KVS). An unsigned or ad-hoc build runs, but its sync stays local.

## How sync behaves

- Off by default on both devices. Saved clips need a second toggle. Sync never reads the
  pasteboard; the Mac only writes to it when you click Copy.
- One KVS key per collection (`cx.sync.v1.<kind>`) holding records `{id, updatedAt, deleted, payload}`.
  Items stay raw JSON, so fields one side does not know about survive (commands are handled
  without a fixed schema).
- Each device keeps a shadow of the last state it agreed with iCloud, so it can tell its own edits
  and deletions from remote ones. Per item, the newer change wins; on a tie a live copy beats a
  deletion. A later edit beats an earlier delete.
- With no shadow (first sync, or after turning sync off and on), sync is a union: it never deletes.
- A collection whose local data cannot be decoded is skipped and reported, never overwritten.
  Tombstones expire after 90 days. Caps: 500 snippets/links, 200 commands, 100 terms, 50 clips;
  a collection over ~900 KB is not uploaded and the error shows in settings.
