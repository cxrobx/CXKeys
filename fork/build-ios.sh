#!/usr/bin/env bash
# Build CXKeys from the sync worktree and put it on the iPhone Duo.
#   fork/build-ios.sh build      Build and sign. Installs nothing, so it can run beside the tests.
#   fork/build-ios.sh install    Install that build, once its exact code has passed the tests.
#   fork/build-ios.sh rollback   Put the previous build back on the phone.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
[ -f "$CONFIG" ] || die "No $CONFIG. See fork/README.md."
BUNDLE=com.cx.cxkeys

# The build number of CXKeys on the phone, or nothing when the phone can't be reached.
on_phone() {
  local json="$OUT/phone.json"
  xcrun devicectl device info apps --device "$CXKEYS_DEVICE_COREDEVICE_ID" --bundle-id "$BUNDLE" --json-output "$json" > /dev/null 2>&1 || return 0
  python3 -I -c 'import json,sys; a=json.load(open(sys.argv[1]))["result"]["apps"]; print(a[0]["bundleVersion"] if a else "")' "$json"
}

send() {
  for attempt in 1 2; do
    # A Wi-Fi install can drop its connection; one retry is the documented fix.
    if xcrun devicectl device install app --device "$CXKEYS_DEVICE_COREDEVICE_ID" "$1"; then break; fi
    [ "$attempt" = 1 ] || die "The install failed twice."
  done
  local want have; want="$(number_of "$1")"; have="$(on_phone)"
  [ "$have" = "$want" ] || die "The phone says build ${have:-unknown}, not $want."
  echo "CXKeys build $want is on the phone."
}

build() {
  [ -d "$WT" ] || die "Nothing to build. Start with: fork/sync.sh merge"
  if merging || [ -n "$(wt diff HEAD --name-only -- ios app ":!$PROJ")" ]; then die "Commit first, with: fork/sync.sh verify"; fi
  local tree phone last next code=0 log="$OUT/build.log" destination="platform=iOS,id=$CXKEYS_DEVICE_UDID"
  tree="$(app_tree "$WT" HEAD)"
  phone="$(on_phone)"; last="$(cat "$STATE/last-build" 2> /dev/null || echo 0)"
  next=$(( (${phone:-0} > last ? ${phone:-0} : last) + 1 ))
  [ "$next" -gt 1 ] || die "Can't tell which build number comes next: the phone is unreachable and $STATE/last-build is missing."
  # Xcode refuses a phone it can't reach. Signing doesn't need it: the profile already lists it.
  [ -n "$phone" ] || destination="generic/platform=iOS"
  (cd "$WT/ios" && xcodegen generate --quiet --use-cache)
  say "CXKeys build $next (log: $log)"
  (cd "$WT/ios" && CX_XCODEBUILD_LOCK_WAIT="${CX_XCODEBUILD_LOCK_WAIT:-6000}" xcodebuild -project HEXMobile.xcodeproj -scheme "$SCHEME" -configuration Release \
    -destination "$destination" -derivedDataPath "$OUT/dd" -allowProvisioningUpdates \
    -authenticationKeyPath "$CXKEYS_ASC_KEY_PATH" -authenticationKeyID "$CXKEYS_ASC_KEY_ID" \
    -authenticationKeyIssuerID "$CXKEYS_ASC_ISSUER_ID" DEVELOPMENT_TEAM="$CXKEYS_TEAM_ID" \
    CURRENT_PROJECT_VERSION="$next" build) > "$log" 2>&1 || code=$?
  [ "$code" != 75 ] || die "The build never started: the build queue was too long. Run it again. Log: $log" 6
  if [ "$code" != 0 ]; then
    { grep -E "error:" "$log" || tail -3 "$log"; } | sort -u | head -20 >&2
    die "The build failed (exit $code). Log: $log" 3
  fi
  local app="$OUT/dd/Build/Products/Release-iphoneos/HEX.app"
  codesign --verify --deep "$app"
  [ "$(number_of "$app")" = "$next" ] || die "Built the wrong number."
  echo "$next" > "$STATE/last-build"
  # Set aside with the code it was built from, so a later build can't be mistaken for it.
  replace "$app" "$OUT/ready"
  echo "$tree" > "$OUT/ready/tree"
  echo "Built $next."
}

# Puts a copy of app $1 in folder $2, in place of the copy this script left there before.
replace() {
  mkdir -p "$2"
  rsync -a --delete "$1/" "$2/HEX.app/"
}

install() {
  local ready="$OUT/ready/HEX.app" tree phone
  tree="$(cat "$OUT/ready/tree" 2> /dev/null || true)"
  [ -d "$ready" ] && [ -n "$tree" ] || die "No finished build. Run: fork/build-ios.sh build"
  [ "$(tested_tree "$ROOT" "$BRANCH")" = "$(cat "$STATE/tested" 2> /dev/null)" ] ||
    die "$BRANCH isn't the code that passed the full tests. Run fork/sync.sh test, then land." 3
  [ "$tree" = "$(app_tree "$ROOT" "$BRANCH")" ] ||
    die "$BRANCH isn't the code that was built. Build again." 4
  # The phone may be running a change another session hasn't committed. This build would undo it.
  [ -z "$(git -C "$ROOT" status --porcelain -- ios)" ] || die "The main checkout has unsaved iPhone changes that may be on the phone already. Not installed." 4
  phone="$(on_phone)"
  [ -n "$phone" ] || die "The phone can't be reached. Build $(number_of "$ready") is ready: fork/build-ios.sh install" 5
  [ "$phone" -lt "$(number_of "$ready")" ] || die "The phone has build $phone already. Build again for a newer number." 4
  # Keep the build that's on the phone now, for rollback.
  if [ -d "$OUT/current/HEX.app" ] && [ "$(number_of "$OUT/current/HEX.app")" = "$phone" ]; then
    replace "$OUT/current/HEX.app" "$OUT/previous"
  else
    echo "Note: build $phone came from elsewhere, so rollback would go to $( [ -d "$OUT/previous/HEX.app" ] && number_of "$OUT/previous/HEX.app" || echo nothing)."
  fi
  send "$ready"
  replace "$ready" "$OUT/current"
}

rollback() {
  local app="$OUT/previous/HEX.app"
  [ -d "$app" ] || die "No previous build kept."
  echo "Putting build $(number_of "$app") back."
  send "$app"
  replace "$app" "$OUT/current"
}

case "${1:-}" in
  build | install | rollback) "$1" ;;
  *) sed -n '2,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
