#!/usr/bin/env bash
# Bring Hex's newest iPhone release into CXKeys. See fork/README.md.
#   fork/sync.sh check    Is there a new release? 0: no, up to date. 10: yes.
#                         11: no, but the last build never reached the phone.
#   fork/sync.sh merge    Merge it in a separate worktree, then run the quick checks and commit.
#   fork/sync.sh verify [--reviewed]   The quick checks again, after fixing something by hand.
#                         --reviewed: every line the lost-line check printed was read and is right.
#   fork/sync.sh test     The full test suite, on the MacBook Pro or here when it's busy.
#   fork/sync.sh land     Move the cxkeys branch to the tested commit and push it.
# Exit codes: 0 done, 2 conflicts to resolve, 3 a check or test failed, 4 cxkeys moved meanwhile,
# 6 the build queues were too long, so nothing ran.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

fetch() {
  git -C "$ROOT" fetch --quiet --no-tags upstream +refs/heads/dev:refs/remotes/upstream/dev
  git -C "$ROOT" fetch --quiet --no-tags --force upstream 'refs/tags/ios-beta-*:refs/tags/ios-beta-*'
}

# Hex tags a commit ios-beta-* only when its iPhone app changed, so desktop-only work never counts.
newest_release() {
  git -C "$ROOT" tag --merged upstream/dev --no-merged "$BRANCH" -l 'ios-beta-*' --sort=-creatordate | head -1
}

check() {
  fetch
  local tag; tag="$(newest_release)"
  if [ -z "$tag" ]; then
    echo "Up to date: no Hex iPhone release that CXKeys doesn't have."
    # The last sync may have finished while the phone was out of reach.
    if [ "$(cat "$OUT/ready/tree" 2> /dev/null)" = "$(app_tree "$ROOT" "$BRANCH")" ] &&
      [ "$(number_of "$OUT/ready/HEX.app")" != "$(number_of "$OUT/current/HEX.app" 2> /dev/null)" ]; then
      echo "Build $(number_of "$OUT/ready/HEX.app") isn't on the phone yet. Run: fork/build-ios.sh install"
      return 11
    fi
    return 0
  fi
  echo "New Hex iPhone release: $tag"
  git -C "$ROOT" log --format='  %h %ad %s' --date=short "$BRANCH..$tag" -- ios
  return 10
}

merge() {
  fetch
  if [ -d "$WT" ]; then
    merging && die "A merge is already in progress in $WT. Finish it with: fork/sync.sh verify" 2
    unstage_project
    [ -z "$(wt status --porcelain --untracked-files=no)" ] || die "$WT has uncommitted changes. Look at them first."
    if [ "$(wt rev-parse HEAD)" != "$(git -C "$ROOT" rev-parse "$BRANCH")" ] &&
      ! git -C "$ROOT" merge-base --is-ancestor "$(wt rev-parse HEAD)" "$BRANCH"; then
      die "$WT holds a sync that hasn't landed. Carry on with verify, test or land."
    fi
    wt checkout --quiet --detach "$BRANCH"
  else
    git -C "$ROOT" worktree add --quiet --detach "$WT" "$BRANCH"
  fi
  local tag; tag="$(newest_release)"
  [ -n "$tag" ] || { echo "Up to date."; return 0; }
  # rerere replays a conflict that was resolved before.
  git -C "$ROOT" config rerere.enabled true
  git -C "$ROOT" config rerere.autoupdate true
  say "merge $tag ($(git -C "$ROOT" rev-list --count "$BRANCH..$tag") commits)"
  wt merge --no-ff --no-commit "$tag" > "$OUT/merge.log" 2>&1 || true
  merging || { cat "$OUT/merge.log"; die "The merge didn't start."; }
  if [ -n "$(wt diff --name-only --diff-filter=U)" ]; then
    echo "Conflicts to resolve in $WT, then run: fork/sync.sh verify"
    wt diff --name-only --diff-filter=U | sed 's/^/  /'
    exit 2
  fi
  verify
}

# Compares the app's identity with what the CXKeys build needs. Prints what's wrong.
identity() {
  local bad=0 ids
  ids="$(grep -hoE 'PRODUCT_BUNDLE_IDENTIFIER = [^;]+' "$WT/$PROJ/project.pbxproj" | sort -u | grep -vE '= "?com\.cx\.cxkeys[a-z.]*"?$' || true)"
  [ -z "$ids" ] || { echo "A target isn't CXKeys': $ids"; bad=1; }
  if (cd "$WT" && grep -rnE 'group\.anomaly|anomaly\.hex\.mobile|hex-dictation|5NZ4Q7NXJ4' ios/project.yml ios/HEXMobile ios/HEXKeyboard ios/HEXShared ios/HEXWidgets ios/HEXActivity \
    --include='*.swift' --include='*.yml' --include='*.plist'); then
    echo "Hex's own app group, URL scheme or team is back (above)."; bad=1
  fi
  # CXKeys signs with its own copies, so a permission Hex adds has to be added there too.
  local first="HEAD" second="MERGE_HEAD"
  merging || { first="HEAD^1"; second="HEAD^2"; }
  if wt rev-parse -q --verify "$second" > /dev/null; then
    local base; base="$(wt merge-base "$first" "$second")"
    if ! wt diff --quiet "$base" "$second" -- 'ios/*.entitlements' && [ -z "${REVIEWED:-}" ]; then
      echo "Hex changed its entitlements. Copy what applies to ios/CXSigning, then verify --reviewed:"
      wt diff "$base" "$second" -- 'ios/*.entitlements'; bad=1
    fi
  fi
  return $bad
}

verify() {
  [ -d "$WT" ] || die "Nothing to verify. Start with: fork/sync.sh merge"
  unstage_project
  local failed=0 markers
  markers="$(cd "$WT" && git grep -lE '^(<{7}|>{7}) ' -- ios scripts README.md || true)"
  [ -z "$markers" ] || die "Conflict markers left in: $markers" 2

  if merging; then
    say "lines a conflict could have dropped"
    if ! python3 -I "$SCRIPTS/lost_lines.py" "$WT" HEAD MERGE_HEAD > "$OUT/lost-lines.txt"; then
      cat "$OUT/lost-lines.txt"
      if [ -n "${REVIEWED:-}" ]; then echo "Reviewed."; else
        echo "Read each one. Fix what's wrong, then: fork/sync.sh verify --reviewed"; failed=1
      fi
    else echo "None."; fi
  fi

  say "project, identity and privacy"
  (cd "$WT/ios" && xcodegen generate --quiet)
  identity || failed=1
  "$WT/scripts/audit-ios-privacy.sh" --source-only || failed=1
  say "Mac library sync"
  # Its own build folder: two runs at once would share the default one.
  (cd "$WT/ios/CXKeysMac" && TMPDIR="${TMPDIR:-/tmp}" zsh scripts/test.sh) || failed=1
  [ "$failed" = 0 ] || die "Checks failed. Nothing was committed." 3

  if merging; then
    local tag; tag="$(git -C "$ROOT" tag --points-at "$(wt rev-parse MERGE_HEAD)" -l 'ios-beta-*' | head -1)"
    wt add --update
    wt commit --quiet -m "Merge Hex ${tag:-$(wt rev-parse --short MERGE_HEAD)} into CXKeys"
  elif [ -n "$(wt status --porcelain --untracked-files=no)" ]; then
    die "The checks pass, but $WT has uncommitted fixes. Commit them, then: fork/sync.sh test"
  fi
  echo "Ready to test: $(wt log --oneline -1)"
}

# Runs the suite, or the tests named after the result's name, on the MacBook Pro or else here.
# Leaves $OUT/NAME.xcresult and $OUT/NAME.log. Its exit code says nothing about the tests: read the result.
run_tests() {
  local name="$1" code=0; shift
  local result="$OUT/$name.xcresult" log="$OUT/$name.log"
  local args=(-project HEXMobile.xcodeproj -scheme "$SCHEME" -destination "platform=iOS Simulator,id=$CXKEYS_SIMULATOR"
    -resultBundlePath "$result" "$@")
  # Xcode won't write over a result. Keep the last one, no more.
  fresh() { if [ -e "$result" ]; then rm -rf "${OUT:?}/$name-previous.xcresult"; mv "$result" "$OUT/$name-previous.xcresult"; fi; }
  fresh
  echo "Log: $log"
  # Both waits and the run have to fit in the two hours a background command gets.
  (cd "$WT/ios" && on-laptop --wait "${CXKEYS_LAPTOP_WAIT:-20}" xcodebuild "${args[@]}" test) > "$log" 2>&1 || code=$?
  if [ "$code" = 75 ] || [ "$code" = 125 ]; then
    echo "The MacBook Pro couldn't run it (exit $code). Running it here."
    fresh; code=0
    (cd "$WT/ios" && CX_XCODEBUILD_LOCK_WAIT="${CX_XCODEBUILD_LOCK_WAIT:-4200}" xcodebuild "${args[@]}" -derivedDataPath "$OUT/dd-test" test) > "$log" 2>&1 || code=$?
  fi
  [ "$code" != 75 ] || die "No tests ran: both build queues were too long. Run it again. Log: $log" 6
  [ -e "$result" ] || { grep -vE '^$' "$log" | tail -3 | cut -c1-300; die "No tests ran (exit $code)." 3; }
}

tests() {
  [ -d "$WT" ] || die "Nothing to test."
  if merging || [ -n "$(wt status --porcelain --untracked-files=no)" ]; then die "Commit first, with: fork/sync.sh verify"; fi
  local tree failed="$OUT/failed.txt" only=() test
  tree="$(tested_tree "$WT" HEAD)"
  (cd "$WT/ios" && xcodegen generate --quiet --use-cache)
  # Only in the index, and taken out again: the project never gets committed.
  trap unstage_project EXIT
  wt add --force -- "$PROJ"
  say "full test suite"
  run_tests test
  if ! python3 -I "$SCRIPTS/test_summary.py" "$OUT/test.xcresult" "$SCRIPTS/known-failures.txt" "$failed"; then
    [ -s "$failed" ] || die "The run isn't usable." 3
    [ "$(wc -l < "$failed")" -le 10 ] || die "Too many failures to be a matter of timing." 3
    # Timing on a busy Mac fails a test now and then. Alone, it has to pass three times out of three.
    say "the failed tests alone, three times each"
    while read -r test; do only+=("-only-testing:$test"); done < "$failed"
    run_tests retest -test-iterations 3 "${only[@]}"
    python3 -I "$SCRIPTS/test_summary.py" --rerun "$OUT/retest.xcresult" "$failed" || die "Tests failed." 3
    echo "Passed alone, three times each: $(paste -sd ' ' "$failed")"
  fi
  echo "$tree" > "$STATE/tested"
}

land() {
  [ -d "$WT" ] || die "Nothing to land."
  if merging || [ -n "$(wt status --porcelain --untracked-files=no)" ]; then die "Commit first, with: fork/sync.sh verify"; fi
  [ "$(cat "$STATE/tested" 2> /dev/null)" = "$(tested_tree "$WT" HEAD)" ] || die "This exact code hasn't passed the full tests. Run: fork/sync.sh test" 3
  local sha; sha="$(wt rev-parse HEAD)"
  git -C "$ROOT" fetch --quiet origin "$BRANCH"
  for ref in "$BRANCH" "origin/$BRANCH"; do
    wt merge-base --is-ancestor "$ref" "$sha" ||
      die "$ref has commits this sync doesn't. In $WT: git merge $ref, then verify, test and land again." 4
  done
  say "secrets in what CXKeys has and Hex doesn't"
  wt diff upstream/dev...HEAD | gitleaks stdin --redact --no-banner || die "gitleaks found something. Not pushed." 3
  say "land"
  if [ "$(git -C "$ROOT" symbolic-ref --quiet --short HEAD)" = "$BRANCH" ]; then
    # Fast-forward only: git refuses if another session's unsaved edits are in the way.
    git -C "$ROOT" merge --quiet --ff-only "$sha" || die "The main checkout has edits to files this sync changes. Not landed." 4
  else
    git -C "$ROOT" fetch --quiet . "$sha:refs/heads/$BRANCH"
  fi
  git -C "$ROOT" push --quiet origin "$BRANCH"
  echo "Pushed: $(git -C "$ROOT" log --oneline -1 "$BRANCH")"
}

[ "${2:-}" = "--reviewed" ] && REVIEWED=1
case "${1:-}" in
  check | merge | verify | land) "$1" ;;
  test) : "${CXKEYS_SIMULATOR:?Set it in $CONFIG (fork/README.md)}"; tests ;;
  *) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
