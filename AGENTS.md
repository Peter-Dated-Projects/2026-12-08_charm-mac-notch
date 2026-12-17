# Charm Notch

A native macOS menu-bar utility: a Dynamic Island-style floating panel (the "island") with Files (a shelf for dropped files), a timer, Voice (voice notes transcribed on-device) and Spotify control. Code, targets and folders still say `Island`; only the product is called Charm Notch. Swift, SwiftUI for views, AppKit for the window. One dependency, VoiceGlowKit (Libraries.dev, MIT, SwiftPM, `main` branch), and no backend.

The product spec is the Notion page "macOS Floating Island — Clipboard & Spotify" and its phase pages; its clipboard module has since been replaced by Files. [README.md](README.md) covers behaviour, permissions, what has and hasn't been verified, and where the build departs from the spec. Read its "What was verified" table before trusting any behaviour that isn't unit-tested.

## Commands

Use `./frieren.sh`. It is the only entrypoint; `scripts/` does not exist and shouldn't be added as an alternative.

| Command | What it does |
| --- | --- |
| `./frieren.sh setup` | Checks Xcode, creates `.env.deploy`. |
| `./frieren.sh run [args]` | Build and launch. `--demo-data` uses fakes. |
| `./frieren.sh stop` / `status` / `logs` | Manage the running app. |
| `./frieren.sh test unit` | 231 tests, ~70 s, nothing on screen. Also what plain `./frieren.sh test` runs. Run this after every change. |
| `./frieren.sh test ui` | Drives the real pointer and keyboard. Needs UI automation enabled (README, "Testing"). |
| `./frieren.sh screenshots` | Renders all 33 states to `artifacts/screenshots/`. Look at them after any view change. |
| `./frieren.sh package` | Universal Release DMG in `dist/`, signed with the sign-key certificate. Checks hardened runtime and entitlements. |
| `./frieren.sh sign-key` | Creates the self-signed code-signing certificate in `secrets/` if missing and imports it into the login keychain. Every build (`build`, `run`, `test`, `screenshots`, `package`, `publish`) is signed with it, and stops if it's missing, so macOS permissions survive updates. `setup` runs it. |
| `./frieren.sh update-key` | Creates `secrets/update-signing.key` if missing and writes its public half to `Config/Info.plist`. |
| `./frieren.sh publish [notes]` | **Creates a public GitHub release** `v<major>.<minor>.<patch>` that every installed copy offers as an update. Major.minor is `MARKETING_VERSION`; the patch is automatic. Never run it without being asked. |
| `./frieren.sh release` | **Uploads to Apple's notary service.** Developer ID signing and notarization; see `docs/release.md`. Never run it without being asked. |

## Where things are

| Path | Responsibility |
| --- | --- |
| `Island/App/AppEnvironment.swift` | Composition root. The only place that chooses real or fake services, and the only place that connects the window layer to the features. |
| `Island/App/LaunchConfiguration.swift` | Launch arguments. `--ui-testing` or `--demo-data` selects fakes everywhere. |
| `Island/App/DeepLink.swift` | Parses `charmnotch://` URLs. `AppEnvironment.handle(_:)` carries them out; the URL type is declared in `Config/Info.plist`. |
| `raycast/` | The Raycast extension (TypeScript). It only opens `charmnotch://` URLs with `open -g`. `npm run dev` registers it with Raycast. |
| `Island/App/AppUpdater.swift` | Updates: the GitHub release feed, download and Ed25519 check, the one-rename bundle swap, and the relaunch helper. `Tools/UpdateSigningCommand.swift` is the signing side. |
| `Island/App/StatusItemController.swift`, `SettingsWindowController.swift` | The menu bar icon and the settings window, both plain AppKit. |
| `Config/Island.entitlements` | Two entitlements under the hardened runtime: Apple Events (Spotify) and audio input (voice notes). |
| `Island/App/IslandRootView.swift` | The island's shell: the header (the module dock, and the collapsed live activity) and the selected module's content. |
| `Island/Features/Timer/` | `TimerStore` (dates, not ticks; an injected clock for tests) and `TimerTabView` (setup with the hours/minutes editor, countdown, ring, outline stroke). |
| `Island/Windowing/IslandLayout.swift` | Pure placement maths for any display shape: the body's frame per state and tab, and which header side and slot a point is over. |
| `Island/Windowing/IslandState.swift` | Collapsed / peek / pinned state machine, and `ModuleArrangement` (which module sits in which header slot). Decides hover from the pointer's position. |
| `Island/Windowing/IslandPanelController.swift` | The `NSPanel`: position, focus, dismissal monitors, pointer tracking. Knows nothing about features. |
| `Island/Shared/DesignTokens.swift` | The whole visual system: colours, type scale, radii, motion. |
| `Island/Shared/PanePager.swift` | Panes within a module: horizontal paging (two-finger swipe) and the dots along the bottom, which are buttons and spring-load mid-drag. The pane on show lives in `IslandState.panes`. |
| `Island/Features/Files/` | `FilesStore` (below), `ShelfPane` (what the Files and GIFs panes share: empty state, footer, Clear, Add…), `FilesPane`'s list and `GIFsPane`'s five-column grid. |
| `Island/Features/Files/FilesStore.swift` | Kept files, and with `accepts: [.gif]` the GIFs: one folder per item, copy (an APFS clone) on the same disk, a symlink to the original on another. The drop arrives in `IslandRootView`. |
| `Island/Features/Voice/` | `VoiceNotesStore` (record, live transcription, the model's load state, keep the text), `AudioRecording` (VoiceGlowKit's `VoiceMeter`, resampled to 16 kHz; a fake), `SpeechTranscribing` (a fake), `VoiceTabView` and `VoiceInputGlow`, and `VoicePixels.metal`, the shader that pixelates the glow. |
| `Island/Features/Voice/CohereTranscriber.swift` | Our own Core ML runtime for Cohere Transcribe 2.0 Nano: the pinned Hugging Face download, encoder, greedy decoder with an external KV cache, detokenising, and 30 s windows cut at pauses. `MelSpectrogram` is its front end, ported from FluidAudio. |
| `Island/Features/Spotify/AppleScriptSpotifyController.swift` | The one AppleScript, reply parsing, error mapping. |

## Rules

- **Verify headlessly.** Check behaviour in the unit-test host: an `AppEnvironment` from `TestSupport.environment` (fakes, a throwaway Files folder), views in a window that is never shown, and drags handed straight to the view as in `HeadlessDropTests`. Never verify by driving the user's running app, their pointer, Finder or their real Files folder. `./frieren.sh test ui` is the one exception, and only when the user asks for it.
- **Tests never touch the real Files folder or the real Spotify.** New platform access goes behind a protocol with a fake, and is chosen in `AppEnvironment`. `FilesStore` is handed its folder instead; fakes get a throwaway one.
- **Views don't poll or persist.** They read `@Observable` stores and call them.
- **Views take every colour, font size, radius and animation from `DesignTokens`.** No literal colours or one-off sizes in a view. Surfaces start `contentInset` from the island's edge, text 10 pt further in.
- **Nothing may be reachable by pointer only.** A control that appears on hover also appears on keyboard focus and has an accessibility action.
- **`Windowing/` must not import or name feature types.** The controller takes an opaque `AnyView`.
- **No private APIs and no Screen Recording permission.** Accessibility is allowed for Voice auto-paste only: it is requested only from its Settings toggle, and the one synthesised keystroke is ⌘V after a transcript finishes (`PasteboardVoiceClipboard.paste`), never while Charm Notch has keyboard focus.
- **The microphone opens only from the Record button or a user-configured, enabled push-to-talk shortcut.** The shortcut starts recording when held, shows Voice in the notch when auto-open is enabled, and stops the microphone and finishes the transcript on release. If the shortcut is interrupted or disabled, stop recording without waiting for release. Shortcuts macOS can't register as a hot key (modifiers only, Fn, several keys) use a listen-only event tap and may request Input Monitoring only through an explicit Settings action. No deep link, launch path or timer starts a recording.
- **Updates install only from Install and Relaunch.** The updater may check and download on its own, but nothing replaces or quits the app unasked. A download that fails its signature, or isn't a newer build of the same bundle ID, is discarded before anything is mounted or copied. Debug builds don't check on their own. Tests use `FakeFeed` and a temporary "Applications" folder; never the running app.
- **Major and minor versions are the user's call.** Never change `MARKETING_VERSION` (major.minor) on your own; suggest a bump when a change seems to warrant one, and wait for a yes. `publish` sets only the patch, and never edits the project.
- **Never lose `secrets/update-signing.key`.** Installed copies accept only updates signed with it; a new key means everyone reinstalls by hand.
- **Never lose `secrets/code-signing.key` and `.crt`.** macOS matches permissions to that certificate; a new one means every install grants Microphone, Input Monitoring and Accessibility again. Don't publish an ad-hoc build: `publish` refuses without the certificate.
- **Never launch Spotify except from `launch()`**, which only the Open Spotify button calls.
- **Nothing user- or Spotify-controlled goes into AppleScript source.** Commands and numbers travel as `argv`.
- **`charmnotch://` routes must stay harmless.** Any app or web page can open them, so no route adds, opens or removes files, or launches Spotify. Each new route gets a parsing test in `DeepLinkTests`.

## Gotchas

- **The rename stopped at the product.** `PRODUCT_NAME` is "Charm Notch" (so the app is `Charm Notch.app`), but `PRODUCT_MODULE_NAME` is pinned to `Island` for `@testable import Island`, and the bundle ID (`app.charm.Island`), log subsystem and `Application Support/Island/` store are unchanged so settings, history and macOS permission grants carry over.
- **The Raycast extension sends links with `open -g`.** Without `-g`, macOS brings Charm Notch to the front and the app the user was in loses keyboard focus. Only Settings opens without it.
- **Adding files needs no project edit.** The targets use folder-synchronised groups. `Island.xcodeproj/project.pbxproj` is hand-written; keep it that way unless a setting changes.
- **Launch with `open`, not the binary.** macOS attributes permission prompts to the launching app. `./frieren.sh run` does this correctly.
- **Spotify's scripting dictionary is wrong about units.** `duration` is milliseconds, `player position` is seconds. Volume writes of 1–99 store one less than asked. All three are handled and tested; re-verify if Spotify updates.
- **The window never changes size.** It is as big as the tallest expanded island and mostly transparent; macOS passes clicks and hover through transparent pixels. Opening, closing and switching tab only animate the shape drawn inside it. Resizing the window around the animation is what made the island jump, so don't bring it back.
- **The header's icons stay put.** Each sits a fixed distance from the island's outer edge in both states, and the title grows inward from it. Header content that is inserted or removed mid-animation gets placed at the wrong spot for a frame.
- **The panel takes keyboard focus only when pinned.** A hover peek must stay focus-free. To hand focus back on collapse the panel is ordered out and straight back in, because a non-activating panel gives up key status no other way.
- **`needsPanelToBecomeKey` is overridden to false on the hosting view.** Otherwise a click on some SwiftUI content took focus on mouse-down, which pinned the island, and the same click's mouse-up then toggled it shut.
- **Hover is decided from where the pointer is, not from events.** The panel's `NSTrackingArea` (`.activeAlways`, since Island is never the active app) only says "the pointer moved"; `IslandState.pointerMoved()` compares the position with the island's body and header areas. Never read `event.trackingArea` in `mouseMoved`: it raises an exception.
- **A view at opacity 0 leaves the accessibility tree.** The Files rows' hover buttons do this, which is why the row carries Show in Finder, Copy and Remove accessibility actions.
- **Removing a kept item deletes its folder in the Files directory, never the original.** For a linked item that folder holds only the symlink. Keep it that way.
- **Only the island's shape takes drops.** `.onDrop` sits on the clipped body in `IslandRootView`; drags over the window's transparent area reach the app underneath (verified).
- **A dropped GIF file arrives as a GIF, not a file URL.** SwiftUI's drop providers for a `.gif` carry only `com.compuserve.gif`, so `FilesStore.receive` asks for it in place to get the original file and its name, and falls back to the data (a web page's GIF) only when there is no file.
- **The pager starts on its pane through `defaultScrollAnchor`.** The island rebuilds tab content on every open; with only `scrollPosition` the pager began on pane 0 and scrolled to the selected pane inside the opening spring, so Files slid past when GIFs was open.
- **Bitmap captures can't check animations.** `cacheDisplay` in the test host shows final layout, not the spring in flight, and `visualEffect` doesn't run there. Motion glitches have to be checked by eye on the running app.
- **Adding a pane:** a title in the module's `PanePager` and a case in its content closure. `IslandRootView.dropTarget` decides which store a drop on the island goes to.
- **Adding a module:** a case in `IslandTab` (its order is the dock's order), a content height in `IslandMetrics.contentHeights`, a glyph and spoken label in `IslandHeader`, and its view in `IslandRootView`'s switch. Header slots are `DesignTokens.headerSlotWidth` wide; the view and `IslandPlacement.headerSlot` both use it, so hover follows.
- **Live activities:** `IslandState.liveModule` names the module that fills the collapsed island (today only a running timer). Opening without aiming at a module goes there.
- **`present(_:)` opens without focus and holds** until the pointer has been over the island, so a pointer resting in the window's transparent area can't close an alarm the user hasn't seen.
- **Escape while a timer segment is selected** goes to the content (`IslandState.contentTakesEscape`), and only the next Escape closes the island.
- **Don't clamp an `@Observable` property in its own `didSet`.** Assigning to it there calls the setter again and recurses until the stack overflows. Clamp in a computed property over private storage, as `TimerStore.length` does.
- **Don't bring back `MenuBarExtra(isInserted:)`.** Binding it put SwiftUI into an endless main-menu rebuild as soon as the island took keyboard focus. The menu bar icon is an `NSStatusItem` for that reason, and the app's only SwiftUI scene is an unused `Settings` with its commands removed.
- **A recording holds the island open.** `IslandState.holdsOpen` stops hover from closing it or switching tab; clicks, Escape and Tab still work. Recording outranks a running timer as the live module.
- **Tab and Shift-Tab cycle modules** in the panel's local key monitor, only while the panel is key and `contentTakesEscape` is false (a selected timer segment keeps Tab).
- **The speech model's files are pinned.** `CohereTranscriber.files` lists each path and size at one Hugging Face commit. To move to a new export, change the revision and the list together, and rerun the opt-in model test (`TEST_RUNNER_COHERE_MODEL_DIR=<q8 folder> ./frieren.sh test unit`).
- **Half-precision model inputs are written as `UInt16` bit patterns.** Swift's `Float16` doesn't exist on Intel Macs, and the release is universal.
- **The first transcription compiles the model for the Neural Engine** (about 25 s). `prepare()` starts it when recording starts.
- **Snapshots can't show layer effects.** `cacheDisplay` paints the recording glow white, so `SnapshotTests` passes `showsVoiceGlow: false`. Check `voicePixels` through `ImageRenderer`, as `VoiceTests` does, and the moving glow by eye.
- **Live transcription re-reads the tail.** While recording, `VoiceNotesStore` transcribes the audio since the last cut every `livePeriod`, and past `liveCommit` cuts it at a pause and keeps that text. Core ML passes can't be interrupted, so `stop()` waits for one in flight before the final pass.
- **The model's memory figure is Charm Notch's own growth** (`ProcessMemory.footprint()` before and after load and a warm-up pass). The weights live in macOS's Neural Engine service and aren't counted; say so wherever the number is shown.
- **Xcode 26 needs its Metal toolchain** (`xcodebuild -downloadComponent MetalToolchain`; `./frieren.sh setup` does it) or the build fails on VoiceGlowKit's shader.
- **Closed source.** VoiceGlowKit is MIT and the mel front end is a port of Apache-2.0 code; their notices are in `Island/Acknowledgements.txt`, which ships in the app. Keep it current. `LICENSE` is a proprietary notice; never add code under a licence that requires publishing source.
- **Check accessibility without a pointer.** `AXUIElementCreateApplication` on the running demo app reads the tree and can press any element, even with the screen locked.
- **Behind the lock screen, window bounds look wrong.** macOS scales everything to about 90%, and `CGWindowList` reports the scaled bounds. Trust the `reposition:` line in `./frieren.sh logs` instead.
- **Unit tests run inside the app.** `LaunchConfiguration.isRunningUnitTests` makes the host build nothing, so tests construct their own `AppEnvironment`.
