# Releasing Island

Island is sold outside the Mac App Store, as a signed and notarized disk image. `./frieren.sh release` does every
step. This page covers the one-time setup it needs, and what it does.

## One-time setup

1. **Join the Apple Developer Program** (US$99 a year) at developer.apple.com, as the company that will sell Island.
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

- Set the version: `MARKETING_VERSION` in the Island target's build settings (for example `1.1.0`). The build
  number is set automatically from the number of commits, so it always goes up.
- Commit everything. `release` refuses to run with uncommitted changes, so every release maps to a commit.
- Run `./frieren.sh test unit`, and the manual checks in the README.

## What `./frieren.sh release` does

1. Builds a universal (Apple silicon and Intel) Release app, signed with your Developer ID certificate, with the
   hardened runtime and a secure timestamp. It checks the signature, the hardened runtime and the Apple Events
   entitlement, and fails if any is missing.
2. Puts it in `dist/Island-<version>.dmg` beside a shortcut to Applications, and signs the disk image.
3. **Uploads the disk image to Apple's notary service** and waits for the result, usually a few minutes.
4. Staples the notarization ticket to the disk image, so it opens without a network check, and verifies it
   with Gatekeeper.

If notarization is rejected, the command prints the `notarytool log` command that shows why.

`./frieren.sh package` does step 1 and 2 with an ad-hoc signature and no upload, for testing on your own Mac.

## Entitlements

`Config/Island.entitlements` holds one: `com.apple.security.automation.apple-events`, which the hardened runtime
requires before Island may send Apple Events to Spotify. Adding an entitlement is a release decision: say so in
the pull request.

## Not set up yet

- **Selling and licence keys.** Pick a store (Paddle, Lemon Squeezy or FastSpring are the usual choices for Mac
  apps sold directly) before building trial or licence checks; each has its own licence API.
- **Updates.** Sparkle is the standard updater for directly sold Mac apps. It needs an appcast hosted somewhere
  and an EdDSA signing key.
- **Mac App Store.** It requires the App Sandbox. Island's Spotify control runs `osascript`, which the sandbox
  forbids, so an App Store build would need Spotify control rewritten in-process and an Apple Events exception
  that App Review often refuses.
