# Releasing Charm Notch

Charm Notch is sold outside the Mac App Store, as a signed and notarized disk image. `./frieren.sh release` does every
step. This page covers the one-time setup it needs, and what it does.

## One-time setup

1. **Join the Apple Developer Program** (US$99 a year) at developer.apple.com, as the company that will sell Charm Notch.
2. **Create a Developer ID Application certificate.** In Xcode: Settings → Accounts → your team → Manage
   Certificates → + → Developer ID Application. It goes into your login keychain. Back up its private key: a
   lost key means a new certificate, and older builds keep working but you can't sign new ones with it.
3. **Create an app-specific password** at account.apple.com → Sign-In and Security → App-Specific Passwords.
4. **Store the notarization credentials in the keychain**, once per Mac that releases:

   ```bash
   xcrun notarytool store-credentials island-notary \
     --apple-id you@yourcompany.example --team-id ABCDE12345 --password <app-specific password>
   ```

5. **Fill in `.env.deploy`** (`./frieren.sh setup` creates it): `DEVELOPMENT_TEAM=ABCDE12345` and
   `NOTARY_PROFILE=island-notary`. Neither is secret; the password stays in the keychain.

## Before each release

- Versions are `<major>.<minor>.<patch>`. You set major and minor by hand: `MARKETING_VERSION` in the project's build
  settings, for example `1.2`. `./frieren.sh publish` picks the patch. The build number (`CFBundleVersion`) is the
  commit count; nothing compares it.
- Commit everything. `release` refuses to run with uncommitted changes, so every release maps to a commit.
- Never reuse a version, and keep one copy of the app on a Mac, signed with the one certificate. AGENTS.md, "One copy
  of Charm Notch on the Mac, one build per version", has the checks.
- Run `./frieren.sh test unit`, and the manual checks in `docs/verification.md`.

## What `./frieren.sh release` does

1. Builds a universal (Apple silicon and Intel) Release app, signed with your Developer ID certificate, with the
   hardened runtime and a secure timestamp. It checks the signature, the hardened runtime and the Apple Events
   entitlement, and fails if any is missing.
2. Puts it in `dist/Charm-Notch-<version>.dmg` beside a shortcut to Applications, and signs the disk image.
3. **Uploads the disk image to Apple's notary service** and waits for the result, usually a few minutes.
4. Staples the notarization ticket to the disk image, so it opens without a network check, and verifies it
   with Gatekeeper.

If notarization is rejected, the command prints the `notarytool log` command that shows why.

`./frieren.sh package` does step 1 and 2 signed with the self-signed `sign-key` certificate and no upload, for testing on your own Mac.

## Updates

Installed copies update themselves from GitHub releases. The app asks GitHub without signing in, so the releases must
be on a **public** repository: the one named by `CharmUpdateRepository` in `Config/Info.plist`. Since 2.0 that is the
source repository itself, `Peter-Dated-Projects/2026-12-08_charm-mac-notch`, which is public. (Copies before 2.0
looked at `2026-12-13_charm-notch-releases`, which no longer exists, so they need 2.0 installed by hand once.)

One-time setup:

1. Create that repository on GitHub, public, with a README (a release needs a commit to tag):
   `gh repo create <owner>/<name> --public --add-readme`.
2. `./frieren.sh update-key` creates the Ed25519 signing key in `secrets/update-signing.key` and writes its public
   half to `Config/Info.plist`. **Back the key up.** Installed copies accept only updates signed with it.
3. `./frieren.sh sign-key` creates a self-signed code-signing certificate in `secrets/code-signing.key` and `.crt` and
   imports it into the login keychain. `publish` signs the app with it, so installed copies keep their permissions
   across updates. **Back both files up**, and run `sign-key` on any other Mac that publishes (it imports the existing
   files). Moving to Developer ID later means one more re-grant for everyone.

Each release: `./frieren.sh publish "What changed"`. It reads major.minor from `MARKETING_VERSION`, and takes the
patch as one more than the latest release of that major.minor, or 0 for a new one. With `1.0` and `v1.0.3` published
it makes `1.0.4`; change `MARKETING_VERSION` to `1.1` and the next is `1.1.0`. It refuses a major.minor behind the
latest release. It never edits the project. It builds a universal Release app with that version, puts it in
`dist/Charm-Notch.dmg`, signs the disk image, and creates a release tagged `v<major>.<minor>.<patch>` with
`Charm-Notch.dmg` and `Charm-Notch.dmg.sig` attached.

Installed copies update to any higher version. A build made without `publish` reports only major.minor (`1.0`), and
counts as older than `1.0.0`.

In the app (`Island/App/AppUpdater.swift`), Release builds check about 15 seconds after launch and every six hours;
Settings and the menu bar menu have Check for Updates. A newer release is downloaded to
`~/Library/Caches/app.charm.Island/Updates/`, its signature checked before the disk image is mounted, and the app
inside checked for the same bundle ID and the published version. Then Charm Notch asks once, with the release
notes. Install and Relaunch swaps the whole app bundle in one rename, quits, and a small helper reopens it once the
old process has gone. If the app's folder isn't writable (for example it was run straight from Downloads, which
macOS moves to a read-only location), it says so and changes nothing.

Copies installed before this feature never update themselves; install one build by hand first.

## Entitlements

`Config/Island.entitlements` holds one: `com.apple.security.automation.apple-events`, which the hardened runtime
requires before Charm Notch may send Apple Events to Spotify. Adding an entitlement is a release decision: say so in
the pull request.

## Not set up yet

- **Selling and licence keys.** Pick a store (Paddle, Lemon Squeezy or FastSpring are the usual choices for Mac
  apps sold directly) before building trial or licence checks; each has its own licence API.
- **Mac App Store.** It requires the App Sandbox. Charm Notch's Spotify control runs `osascript`, which the sandbox
  forbids, so an App Store build would need Spotify control rewritten in-process and an Apple Events exception
  that App Review often refuses.
