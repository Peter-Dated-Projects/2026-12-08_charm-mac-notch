#!/usr/bin/env bash
# The one entrypoint for building, running and testing Island. Run ./frieren.sh help.
# Written for the bash 3.2 that ships with macOS.
set -euo pipefail
cd "$(dirname "$0")"

PROJECT="Island.xcodeproj"
SCHEME="Island"
DERIVED="build/DerivedData"
APP="$DERIVED/Build/Products/Debug/Island.app"
BINARY="$APP/Contents/MacOS/Island"
RESULTS="build/results"
LOGS="build/logs"
SNAPSHOTS="artifacts/screenshots"
UI_SCREENSHOTS="artifacts/ui-screenshots"
RELEASE_DERIVED="build/Release"
RELEASE_APP="$RELEASE_DERIVED/Build/Products/Release/Island.app"
DIST="dist"

usage() {
  cat <<'EOF'
Usage: ./frieren.sh <command>

  setup                 Check the toolchain and create .env.deploy from its template.
  build                 Build the app (Debug).
  run [app args...]     Build, then launch Island in the background. Restarts it if already running.
                        Examples:  ./frieren.sh run
                                   ./frieren.sh run --demo-data
                                   ./frieren.sh run --demo-data --simulate-display=notched
  stop                  Quit the Island launched from this checkout.
  status                Show whether it is running, and with which arguments.
  logs                  Follow the running app's messages in the system log. Ctrl-C to stop.
  test [unit|ui|all]    Run tests. Default: all.
                        unit: logic and off-screen renders. Touches nothing on screen.
                        ui:   drives the real island with the mouse and keyboard for a few minutes.
                              Needs UI Automation permission; see README, "Testing".
  screenshots           Render every state to artifacts/screenshots/, and export the UI tests'
                        screenshots to artifacts/ui-screenshots/ if a UI test run exists.
  package               Build a universal Release DMG in dist/, ad-hoc signed. For testing only: other Macs
                        will refuse to open it.
  release               Build, sign with Developer ID, notarize with Apple, staple, and write the DMG you
                        can sell to dist/. Uploads the app to Apple's notary service. Needs .env.deploy;
                        see docs/release.md.
  clean                 Delete build/, artifacts/ and dist/.
  help                  Show this message.

Demo and test launches use fake clipboard and Spotify services. Only a plain `run` uses the real ones.
EOF
}

die() {
  echo "frieren: $*" >&2
  exit 1
}

no_args() {
  [ "$#" -eq 0 ] || die "this command takes no arguments (got: $*)"
}

xcb() {
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$DERIVED" "$@"
}

# PIDs of the Island built in this checkout only, never a copy installed elsewhere.
island_pids() {
  pgrep -f "$PWD/$BINARY" || true
}

cmd_build() {
  mkdir -p "$LOGS"
  echo "Building…"
  if ! xcb build >"$LOGS/build.log" 2>&1; then
    grep -E "error:|warning:|BUILD FAILED" "$LOGS/build.log" | sort -u >&2 || true
    die "build failed. Full log: $LOGS/build.log"
  fi
  grep -E "warning:" "$LOGS/build.log" | grep -v appintentsmetadataprocessor | sort -u || true
  echo "Built $APP"
}

cmd_stop() {
  local pids
  pids="$(island_pids)"
  if [ -z "$pids" ]; then
    echo "Island is not running."
    return 0
  fi
  # shellcheck disable=SC2086
  kill $pids
  echo "Stopped Island (pid $(echo $pids | tr '\n' ' '))."
}

cmd_run() {
  cmd_build
  if [ -n "$(island_pids)" ]; then
    cmd_stop
    sleep 0.5
  fi
  # Launched through LaunchServices, not as a child of this shell, so macOS attributes the clipboard and
  # Automation permission prompts to Island rather than to the terminal.
  if [ "$#" -gt 0 ]; then
    open -n -g "$APP" --args "$@"
  else
    open -n -g "$APP"
  fi
  sleep 1
  [ -n "$(island_pids)" ] || die "Island exited straight after launch. Check ./frieren.sh logs or Console.app."
  cmd_status
}

cmd_status() {
  local pids
  pids="$(island_pids)"
  if [ -z "$pids" ]; then
    echo "Island is not running."
    return 0
  fi
  local pid
  for pid in $pids; do
    echo "Island is running (pid $pid): $(ps -o args= -p "$pid" | sed "s|$PWD/$BINARY|Island|")"
  done
}

cmd_logs() {
  log stream --level debug --style compact --predicate 'subsystem == "app.charm.Island"'
}

# run_tests <name> <xcodebuild args...>
run_tests() {
  local name="$1"
  shift
  mkdir -p "$RESULTS" "$LOGS"
  rm -rf "$RESULTS/$name.xcresult"
  echo "Running $name tests…"
  local status=0
  xcb test -resultBundlePath "$RESULTS/$name.xcresult" "$@" >"$LOGS/test-$name.log" 2>&1 || status=$?
  # The last "Executed" line is the grand total; earlier ones are per-class subtotals.
  grep -E "^Test Case .* failed|: error: " "$LOGS/test-$name.log" | sort -u || true
  if grep -q "failed to initialize for UI testing" "$LOGS/test-$name.log"; then
    echo "UI tests could not start: macOS needs UI Automation enabled and the screen unlocked. See README, Testing."
  fi
  grep -E "Executed [0-9]+ tests" "$LOGS/test-$name.log" | tail -1 | sed 's/^[[:space:]]*//' || true
  grep -E "\*\* TEST (SUCCEEDED|FAILED|EXECUTE FAILED) \*\*" "$LOGS/test-$name.log" || true
  echo "Results: $RESULTS/$name.xcresult   Log: $LOGS/test-$name.log"
  return "$status"
}

cmd_test() {
  local which="${1:-all}"
  [ "$#" -le 1 ] || die "test takes at most one argument: unit, ui or all"
  case "$which" in
    unit) run_tests unit -only-testing:IslandTests ;;
    ui) run_tests ui -only-testing:IslandUITests ;;
    all)
      run_tests unit -only-testing:IslandTests
      run_tests ui -only-testing:IslandUITests
      ;;
    *) die "unknown test suite '$which'. Use unit, ui or all." ;;
  esac
}

cmd_screenshots() {
  rm -rf "$SNAPSHOTS"
  mkdir -p "$SNAPSHOTS"
  # xcodebuild forwards TEST_RUNNER_-prefixed variables to the tests with the prefix removed.
  TEST_RUNNER_ISLAND_SNAPSHOT_DIR="$PWD/$SNAPSHOTS" run_tests snapshots -only-testing:IslandTests/SnapshotTests
  echo "Rendered $(find "$SNAPSHOTS" -name '*.png' | wc -l | tr -d ' ') states to $SNAPSHOTS/"

  if [ -d "$RESULTS/ui.xcresult" ]; then
    rm -rf "$UI_SCREENSHOTS"
    xcrun xcresulttool export attachments --path "$RESULTS/ui.xcresult" --output-path "$UI_SCREENSHOTS" >/dev/null
    echo "Exported $(find "$UI_SCREENSHOTS" -name '*.png' | wc -l | tr -d ' ') UI test screenshots to $UI_SCREENSHOTS/"
  else
    echo "No UI test run found, so no UI test screenshots to export. Run ./frieren.sh test ui first."
  fi
}

cmd_clean() {
  rm -rf build artifacts "$DIST"
  echo "Removed build/, artifacts/ and $DIST/."
}

cmd_setup() {
  command -v xcodebuild >/dev/null || die "Xcode isn't installed. Install it from the App Store, then run this again."
  local version
  version="$(xcodebuild -version | awk 'NR==1 {print $2}')"
  # Folder-synchronised groups in the project file need Xcode 16; the pasteboard APIs need the 15.4 SDK.
  if [ "$(printf '%s\n16.3\n' "$version" | sort -V | head -1)" != "16.3" ]; then
    die "Xcode $version is too old. Island needs Xcode 16.3 or newer."
  fi
  echo "Xcode $version: ok"
  if [ ! -f .env.deploy ]; then
    cp .env.deploy.example .env.deploy
    chmod 600 .env.deploy
    echo "Created .env.deploy. Fill it in before ./frieren.sh release; see docs/release.md."
  else
    echo ".env.deploy already exists: left as it is."
  fi
  echo "Next: ./frieren.sh run --demo-data"
}

# Builds a universal Release app into $RELEASE_APP. Extra arguments are build-setting overrides.
build_release() {
  mkdir -p "$LOGS"
  # The commit count is the build number, so every release has a higher one than the last.
  local build_number
  build_number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
  echo "Building Release (build $build_number)…"
  if ! xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
      -destination "generic/platform=macOS" -derivedDataPath "$RELEASE_DERIVED" \
      CURRENT_PROJECT_VERSION="$build_number" "$@" build >"$LOGS/release.log" 2>&1; then
    grep -E "error:|BUILD FAILED" "$LOGS/release.log" | sort -u >&2 || true
    die "Release build failed. Full log: $LOGS/release.log"
  fi
  codesign --verify --strict --deep "$RELEASE_APP" || die "the built app's signature does not verify"
  # Captured first: grep -q stops reading early, and under pipefail that fails the whole pipeline.
  local signature entitlements
  signature="$(codesign -d --verbose=2 "$RELEASE_APP" 2>&1)"
  entitlements="$(codesign -d --entitlements - --xml "$RELEASE_APP" 2>/dev/null)"
  # Notarization rejects an app without the hardened runtime, and Spotify control fails without its entitlement.
  grep -q "flags=.*runtime" <<<"$signature" || die "the hardened runtime is not enabled"
  grep -q "com.apple.security.automation.apple-events" <<<"$entitlements" \
    || die "the Apple Events entitlement is missing, so Spotify control would fail"
  RELEASE_ENTITLEMENTS="$entitlements"
  echo "Architectures: $(lipo -archs "$RELEASE_APP/Contents/MacOS/Island")"
}

app_version() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$RELEASE_APP/Contents/Info.plist"
}

# make_dmg <path>: a disk image with the app and a shortcut to Applications to drag it onto.
make_dmg() {
  local dmg="$1" staging
  staging="$(mktemp -d)"
  ditto "$RELEASE_APP" "$staging/Island.app"
  ln -s /Applications "$staging/Applications"
  mkdir -p "$DIST"
  hdiutil create -quiet -volname "Island" -srcfolder "$staging" -ov -format UDZO "$dmg"
  rm -rf "$staging"
}

cmd_package() {
  build_release
  local dmg="$DIST/Island-$(app_version)-unsigned.dmg"
  make_dmg "$dmg"
  echo "Wrote $dmg (ad-hoc signed: for testing on this Mac only)."
}

cmd_release() {
  [ -f .env.deploy ] || die "no .env.deploy. Run ./frieren.sh setup, fill it in, see docs/release.md."
  # shellcheck disable=SC1091
  . ./.env.deploy
  [ -n "${DEVELOPMENT_TEAM:-}" ] || die "DEVELOPMENT_TEAM is empty in .env.deploy"
  [ -n "${NOTARY_PROFILE:-}" ] || die "NOTARY_PROFILE is empty in .env.deploy"
  # A release must be rebuildable from a commit, so nothing uncommitted may go into it.
  [ -z "$(git status --porcelain)" ] || die "there are uncommitted changes. Commit them first."
  security find-identity -v -p codesigning | grep -q "Developer ID Application.*($DEVELOPMENT_TEAM)" \
    || die "no 'Developer ID Application' certificate for team $DEVELOPMENT_TEAM in your keychain. See docs/release.md."

  # No injected base entitlements: they include get-task-allow, a debugging permission notarization rejects.
  build_release CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" OTHER_CODE_SIGN_FLAGS=--timestamp CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
  if grep -q "get-task-allow" <<<"$RELEASE_ENTITLEMENTS"; then
    die "the app still carries get-task-allow, which notarization rejects"
  fi
  local dmg="$DIST/Island-$(app_version).dmg"
  make_dmg "$dmg"
  codesign --sign "Developer ID Application" --timestamp "$dmg"

  echo "Submitting to Apple's notary service. This usually takes a few minutes…"
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait \
    | tee "$LOGS/notarize.log"
  grep -q "status: Accepted" "$LOGS/notarize.log" \
    || die "notarization was not accepted. Run: xcrun notarytool log <submission id> --keychain-profile $NOTARY_PROFILE"
  xcrun stapler staple "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
  echo "Wrote $dmg: signed, notarized and stapled. Ready to distribute."
}

command="${1:-help}"
[ "$#" -gt 0 ] && shift
case "$command" in
  setup) no_args "$@"; cmd_setup ;;
  build) no_args "$@"; cmd_build ;;
  run) cmd_run "$@" ;;
  stop) no_args "$@"; cmd_stop ;;
  status) no_args "$@"; cmd_status ;;
  logs) no_args "$@"; cmd_logs ;;
  test) cmd_test "$@" ;;
  screenshots) no_args "$@"; cmd_screenshots ;;
  package) no_args "$@"; cmd_package ;;
  release) no_args "$@"; cmd_release ;;
  clean) no_args "$@"; cmd_clean ;;
  help | -h | --help) usage ;;
  *)
    usage >&2
    die "unknown command '$command'"
    ;;
esac
