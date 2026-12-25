#!/usr/bin/env bash
# The one entrypoint for building, running and testing Charm Notch. Run ./frieren.sh help.
# Written for the bash 3.2 that ships with macOS.
set -euo pipefail
cd "$(dirname "$0")"

PROJECT="Island.xcodeproj"
SCHEME="Island"
# ".noindex" keeps Spotlight, and so Launchpad and Open With, from listing every build as another Charm Notch.
DERIVED="build/DerivedData.noindex"
APP="$DERIVED/Build/Products/Debug/Charm Notch.app"
BINARY="$APP/Contents/MacOS/Charm Notch"
RESULTS="build/results"
LOGS="build/logs"
SNAPSHOTS="artifacts/screenshots"
UI_SCREENSHOTS="artifacts/ui-screenshots"
RELEASE_DERIVED="build/Release.noindex"
RELEASE_APP="$RELEASE_DERIVED/Build/Products/Release/Charm Notch.app"
DIST="dist"
UPDATE_KEY="secrets/update-signing.key"
# A self-signed certificate. Signing every build with it keeps macOS permissions across updates; ad-hoc doesn't.
SIGN_KEY="secrets/code-signing.key"
SIGN_CERT="secrets/code-signing.crt"
SIGN_NAME="Charm Notch Signing"

usage() {
  cat <<'EOF'
Usage: ./frieren.sh <command>

  setup                 Check the toolchain and create .env.deploy from its template.
  build                 Build the app (Debug).
  run [app args...]     Build, then launch Charm Notch in the background. Restarts it if already running.
                        Examples:  ./frieren.sh run
                                   ./frieren.sh run --demo-data
                                   ./frieren.sh run --demo-data --simulate-display=notched
  stop                  Quit the Charm Notch launched from this checkout.
  status                Show whether it is running, and with which arguments.
  logs                  Follow the running app's messages in the system log. Ctrl-C to stop.
  migrate-gifs          Back up the local GIF shelf, then optimize existing items in place.
  test [unit|ui|all]    Run tests. Default: unit (headless; ui drives the real pointer).
                        unit: logic and off-screen renders. Touches nothing on screen.
                        ui:   drives the real island with the mouse and keyboard for a few minutes.
                              Needs UI Automation permission; see README, "Testing".
  screenshots           Render every state to artifacts/screenshots/, and export the UI tests'
                        screenshots to artifacts/ui-screenshots/ if a UI test run exists.
  themes                Open the theme lab (http://127.0.0.1:8765): edit a theme's colours and background
                        image and see the real island rendered with them. Edits are kept as drafts until
                        promoted. Ctrl-C to stop.
  package               Build a universal Release DMG in dist/, signed with the sign-key certificate.
                        Not notarized: other Macs need right-click > Open the first time.
  sign-key              Create the self-signed code-signing certificate in secrets/ if there is none, and
                        import it into the login keychain. Every build (build, run, test, package, publish)
                        is signed with it, so macOS permissions carry over between builds. Back it up.
  update-key            Create the update signing key in secrets/ if there is none, and put its public half in
                        Config/Info.plist. Run once; back the key up.
  publish [notes]       Build version <major>.<minor>.<patch>, sign the DMG with the update key, and create a
                        GitHub release on the repository in Config/Info.plist (CharmUpdateRepository).
                        Major and minor come from MARKETING_VERSION in the project, set by hand; the patch is
                        one more than the last release of that major.minor, or 0. Installed copies update to it.
  release               Build, sign with Developer ID, notarize with Apple, staple, and write the DMG you
                        can sell to dist/. Uploads the app to Apple's notary service. Needs .env.deploy;
                        see docs/release.md.
  clean                 Delete build/, artifacts/ and dist/.
  help                  Show this message.

Demo and test launches use a fake Spotify and throwaway shelves. Plain `run` uses the real shelves;
`migrate-gifs` deliberately updates only the real GIF shelf.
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
    -derivedDataPath "$DERIVED" $SIGNING "$@"
}

# Build settings that sign with the sign-key certificate. Every build uses it, so macOS sees one app whose
# permissions carry over from build to build. Only `release` overrides it, with Developer ID.
signing_settings() {
  local identity
  identity="$(sign_identity)"
  [ -n "$identity" ] || die "no signing certificate in the keychain. Run ./frieren.sh sign-key (once per Mac)."
  echo "CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=$identity"
}

# PIDs of the Charm Notch built in this checkout only, never a copy installed elsewhere.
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
    echo "Charm Notch is not running."
    return 0
  fi
  # shellcheck disable=SC2086
  kill $pids
  echo "Stopped Charm Notch (pid $(echo $pids | tr '\n' ' '))."
}

cmd_run() {
  cmd_build
  if [ -n "$(island_pids)" ]; then
    cmd_stop
    sleep 0.5
  fi
  # Launched through LaunchServices, not as a child of this shell, so macOS attributes the
  # Automation permission prompts to Charm Notch rather than to the terminal.
  if [ "$#" -gt 0 ]; then
    open -n -g "$APP" --args "$@"
  else
    open -n -g "$APP"
  fi
  sleep 1
  [ -n "$(island_pids)" ] || die "Charm Notch exited straight after launch. Check ./frieren.sh logs or Console.app."
  cmd_status
}

cmd_status() {
  local pids
  pids="$(island_pids)"
  if [ -z "$pids" ]; then
    echo "Charm Notch is not running."
    return 0
  fi
  local pid
  for pid in $pids; do
    echo "Charm Notch is running (pid $pid): $(ps -o args= -p "$pid" | sed "s|$PWD/$BINARY|Charm Notch|")"
  done
}

cmd_logs() {
  log stream --level debug --style compact --predicate 'subsystem == "app.charm.Island"'
}

cmd_migrate_gifs() {
  mkdir -p build
  xcrun swiftc -O -o build/migrate-gifs \
    Tools/GIFMigrationCommand.swift Island/Features/Files/{GIFShelfMigration,GIFStorage,GIFVideoPreview}.swift
  build/migrate-gifs
}

# The theme lab's renderers, which its server starts and keeps running: built once, then one for dark and one for
# light. Built apart from other builds, so testing or running the app never replaces them while they run.
cmd_theme_build() {
  DERIVED="build/ThemeLab.noindex"
  mkdir -p "$LOGS"
  if ! xcb build-for-testing >"$LOGS/themes-build.log" 2>&1; then
    grep -E "error:|BUILD FAILED" "$LOGS/themes-build.log" | sort -u >&2 || true
    die "build failed. Full log: $LOGS/themes-build.log"
  fi
}

cmd_theme_worker() {
  [ "$#" -eq 3 ] || die "usage: theme-worker <dark|light> <folder> <server pid> (./frieren.sh themes starts it)"
  DERIVED="build/ThemeLab.noindex"
  mkdir -p "$LOGS" "$RESULTS"
  rm -rf "$RESULTS/themes-$1.xcresult"
  TEST_RUNNER_ISLAND_THEME_LAB_LOOK="$1" TEST_RUNNER_ISLAND_THEME_LAB_WORKER="$2" \
    TEST_RUNNER_ISLAND_THEME_LAB_PARENT="$3" TEST_RUNNER_ISLAND_THEME_IMAGES="$PWD/Tools/ThemeLab/images" \
    xcb test-without-building -only-testing:IslandTests/SnapshotTests/testThemeLabWorker \
    -resultBundlePath "$RESULTS/themes-$1.xcresult" >"$LOGS/themes-$1.log" 2>&1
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
  local which="${1:-unit}"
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
  # Folder-synchronised groups in the project file need Xcode 16; the app targets macOS 15.4.
  if [ "$(printf '%s\n16.3\n' "$version" | sort -V | head -1)" != "16.3" ]; then
    die "Xcode $version is too old. Charm Notch needs Xcode 16.3 or newer."
  fi
  echo "Xcode $version: ok"
  # Xcode 26 ships the Metal compiler separately; the voice glow's shaders need it.
  if ! xcrun -f metal >/dev/null 2>&1 || ! xcrun metal --version >/dev/null 2>&1; then
    echo "Installing Xcode's Metal toolchain (about 700 MB)…"
    xcodebuild -downloadComponent MetalToolchain || die "couldn't install the Metal toolchain"
  fi
  echo "Metal toolchain: ok"
  cmd_sign_key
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
  local signing=""
  # `release` passes its Developer ID identity; everything else signs with the sign-key certificate, without the
  # debugger's get-task-allow.
  case "$*" in *CODE_SIGN_IDENTITY=*) ;; *) signing="$SIGNING CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO" ;; esac
  if ! xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
      -destination "generic/platform=macOS" -derivedDataPath "$RELEASE_DERIVED" \
      CURRENT_PROJECT_VERSION="$build_number" $signing "$@" build >"$LOGS/release.log" 2>&1; then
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
  grep -q "com.apple.security.device.audio-input" <<<"$entitlements" \
    || die "the audio input entitlement is missing, so voice notes couldn't open the microphone"
  grep -q "com.apple.security.personal-information.calendars" <<<"$entitlements" \
    || die "the calendars entitlement is missing, so Calendar couldn't read events"
  if [ -n "$signing" ]; then
    codesign -d -r- "$RELEASE_APP" 2>&1 | grep -q "certificate leaf = H\"$(sign_identity | tr 'A-F' 'a-f')\"" \
      || die "the build isn't signed with the sign-key certificate"
    grep -q "get-task-allow" <<<"$entitlements" && die "the build carries the debugger's get-task-allow entitlement"
  fi
  RELEASE_ENTITLEMENTS="$entitlements"
  echo "Architectures: $(lipo -archs "$RELEASE_APP/Contents/MacOS/Charm Notch")"
}

app_version() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$RELEASE_APP/Contents/Info.plist"
}

# make_dmg <path>: a disk image with the app and a shortcut to Applications to drag it onto.
make_dmg() {
  local dmg="$1" staging
  staging="$(mktemp -d)"
  ditto "$RELEASE_APP" "$staging/Charm Notch.app"
  ln -s /Applications "$staging/Applications"
  mkdir -p "$DIST"
  hdiutil create -quiet -volname "Charm Notch" -srcfolder "$staging" -ov -format UDZO "$dmg"
  rm -rf "$staging"
}

# The SHA-1 of the signing certificate, the identity codesign is given. Empty when it isn't in the keychain.
sign_identity() {
  [ -f "$SIGN_CERT" ] || return 0
  local hash
  hash="$(/usr/bin/openssl x509 -noout -fingerprint -sha1 -in "$SIGN_CERT" | sed 's/.*=//; s/://g')"
  # Without -v: the certificate is self-signed, so macOS lists it as untrusted, and codesign still uses it.
  if security find-identity -p codesigning | grep -q "$hash"; then echo "$hash"; fi
}

cmd_sign_key() {
  if [ ! -f "$SIGN_KEY" ]; then
    local config
    config="$(mktemp)"
    printf '%s\n' "[req]" "distinguished_name=dn" "x509_extensions=ext" "prompt=no" "[dn]" "CN=$SIGN_NAME" \
      "[ext]" "basicConstraints=critical,CA:false" "keyUsage=critical,digitalSignature" \
      "extendedKeyUsage=critical,codeSigning" >"$config"
    # /usr/bin/openssl (LibreSSL): macOS's `security import` can't read OpenSSL 3's PKCS#12 encryption.
    (umask 077 && /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$config" \
      -keyout "$SIGN_KEY" -out "$SIGN_CERT" 2>/dev/null)
    rm -f "$config"
    echo "Created $SIGN_KEY and $SIGN_CERT. Back both up: a new certificate means every install re-grants permissions once."
  fi
  if [ -z "$(sign_identity)" ]; then
    local p12 pass
    p12="$(mktemp -d)/sign.p12"
    pass="$(uuidgen)"
    /usr/bin/openssl pkcs12 -export -inkey "$SIGN_KEY" -in "$SIGN_CERT" -name "$SIGN_NAME" -out "$p12" -passout "pass:$pass"
    # SIGN_KEYCHAIN is for CI, which can't answer the login keychain's permission box.
    security import "$p12" -k "${SIGN_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}" -P "$pass" -T /usr/bin/codesign >/dev/null
    rm -rf "$(dirname "$p12")"
    [ -n "$(sign_identity)" ] || die "imported the certificate, but codesign can't find it in the keychain"
    echo "Imported '$SIGN_NAME' into the login keychain."
  fi
  echo "Signing identity: $(sign_identity)"
}

cmd_package() {
  build_release
  local dmg="$DIST/Charm-Notch-$(app_version)-unsigned.dmg"
  make_dmg "$dmg"
  echo "Wrote $dmg (self-signed, not notarized)."
}

update_signing() {
  mkdir -p build
  xcrun swiftc -O -parse-as-library -o build/update-signing Tools/UpdateSigningCommand.swift
}

info_value() {
  /usr/libexec/PlistBuddy -c "Print :$1" Config/Info.plist 2>/dev/null || true
}

cmd_update_key() {
  update_signing
  if [ ! -f "$UPDATE_KEY" ]; then
    (umask 077 && build/update-signing generate >"$UPDATE_KEY")
    echo "Created $UPDATE_KEY. Back it up somewhere safe: installed copies accept only updates signed with it."
  fi
  local public
  public="$(build/update-signing public <"$UPDATE_KEY")"
  if [ "$(info_value CharmUpdatePublicKey)" != "$public" ]; then
    /usr/libexec/PlistBuddy -c "Delete :CharmUpdatePublicKey" Config/Info.plist 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :CharmUpdatePublicKey string $public" Config/Info.plist
    echo "Wrote the public key to Config/Info.plist. Builds made from now on accept updates signed with this key."
  fi
  echo "Update public key: $public"
}

cmd_publish() {
  [ "$#" -le 1 ] || die "publish takes at most one argument: the release notes, quoted"
  local notes="${1:-}" repo visibility base latest last_base patch version tag
  repo="$(info_value CharmUpdateRepository)"
  [ -n "$repo" ] || die "CharmUpdateRepository is empty in Config/Info.plist"
  [ -f "$UPDATE_KEY" ] || die "no update signing key. Run ./frieren.sh update-key first."
  update_signing
  [ "$(build/update-signing public <"$UPDATE_KEY")" = "$(info_value CharmUpdatePublicKey)" ] \
    || die "Config/Info.plist's CharmUpdatePublicKey doesn't match $UPDATE_KEY. Run ./frieren.sh update-key."
  gh auth status >/dev/null 2>&1 || die "the GitHub CLI isn't signed in. Run: gh auth login"
  visibility="$(gh repo view "$repo" --json visibility -q .visibility 2>/dev/null)" \
    || die "can't find $repo. Create it as a public repository with a README first; see docs/release.md."
  # Installed copies ask GitHub without signing in, so they can only see a public repository's releases.
  [ "$visibility" = "PUBLIC" ] || die "$repo is $visibility. Updates need a public repository."
  [ -z "$(git status --porcelain)" ] || echo "Note: publishing a build with uncommitted changes."

  # Major and minor are the project's MARKETING_VERSION, changed only by hand. Only the patch is worked out here.
  base="$(awk -F' = ' '/MARKETING_VERSION = /{gsub(/[; \t]/, "", $2); print $2; exit}' "$PROJECT/project.pbxproj")"
  [[ "$base" =~ ^[0-9]+\.[0-9]+$ ]] || die "MARKETING_VERSION is '$base'. Set it to <major>.<minor>, for example 1.2."
  latest="$(gh release view --repo "$repo" --json tagName -q .tagName 2>/dev/null || true)"
  patch=0
  if [[ "$latest" =~ ^v([0-9]+\.[0-9]+)\.([0-9]+)$ ]]; then
    last_base="${BASH_REMATCH[1]}"
    if [ "$last_base" = "$base" ]; then
      patch=$((BASH_REMATCH[2] + 1))
    elif [ "$(printf '%s\n%s\n' "$last_base" "$base" | sort -V | tail -1)" != "$base" ]; then
      die "MARKETING_VERSION $base is behind the latest release, $latest. Installed copies would never update to it."
    fi
  fi
  version="$base.$patch"
  tag="v$version"
  echo "Publishing $version (latest release: ${latest:-none})."
  build_release MARKETING_VERSION="$version"
  [ "$(app_version)" = "$version" ] || die "the build says it is $(app_version), not $version"
  local dmg="$DIST/Charm-Notch.dmg"
  make_dmg "$dmg"
  build/update-signing sign "$dmg" <"$UPDATE_KEY" >"$dmg.sig"
  gh release create "$tag" "$dmg" "$dmg.sig" --repo "$repo" --title "Charm Notch $version" \
    --notes "${notes:-Charm Notch $version.}"
  echo "Published $tag: https://github.com/$repo/releases/tag/$tag"
  echo "Installed copies find it within six hours, or at once from Check for Updates."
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
  local dmg="$DIST/Charm-Notch-$(app_version).dmg"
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
# Looked up once, before any output is sent to a log, so a missing certificate is reported here.
SIGNING=""
case "$command" in
  build|run|test|screenshots|theme-build|theme-worker|package|publish) SIGNING="$(signing_settings)" || exit 1 ;;
esac

case "$command" in
  setup) no_args "$@"; cmd_setup ;;
  build) no_args "$@"; cmd_build ;;
  run) cmd_run "$@" ;;
  stop) no_args "$@"; cmd_stop ;;
  status) no_args "$@"; cmd_status ;;
  logs) no_args "$@"; cmd_logs ;;
  migrate-gifs) no_args "$@"; cmd_migrate_gifs ;;
  test) cmd_test "$@" ;;
  screenshots) no_args "$@"; cmd_screenshots ;;
  themes) no_args "$@"; exec python3 -I Tools/ThemeLab/server.py ;;
  theme-build) no_args "$@"; cmd_theme_build ;;
  theme-worker) cmd_theme_worker "$@" ;;
  package) no_args "$@"; cmd_package ;;
  update-key) no_args "$@"; cmd_update_key ;;
  sign-key) no_args "$@"; cmd_sign_key ;;
  publish) cmd_publish "$@" ;;
  release) no_args "$@"; cmd_release ;;
  clean) no_args "$@"; cmd_clean ;;
  help | -h | --help) usage ;;
  *)
    usage >&2
    die "unknown command '$command'"
    ;;
esac
