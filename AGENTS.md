# Island

A native macOS menu-bar utility: a Dynamic Island-style floating panel with two modules, clipboard history and Spotify control. Swift, SwiftUI for views, AppKit for the window. No third-party dependencies, no backend.

The product spec is the Notion page "macOS Floating Island — Clipboard & Spotify" and its phase pages. [README.md](README.md) covers behaviour, permissions, what has and hasn't been verified, and where the build departs from the spec. Read its "What was verified" table before trusting any behaviour that isn't unit-tested.

## Commands

Use `./frieren.sh`. It is the only entrypoint; `scripts/` does not exist and shouldn't be added as an alternative.

| Command | What it does |
| --- | --- |
| `./frieren.sh setup` | Checks Xcode, creates `.env.deploy`. |
| `./frieren.sh run [args]` | Build and launch. `--demo-data` uses fakes. |
| `./frieren.sh stop` / `status` / `logs` | Manage the running app. |
| `./frieren.sh test unit` | 172 tests, ~15 s, nothing on screen. Run this after every change. |
| `./frieren.sh test ui` | Drives the real pointer and keyboard. Needs UI automation enabled (README, "Testing"). |
| `./frieren.sh screenshots` | Renders all 26 states to `artifacts/screenshots/`. Look at them after any view change. |
| `./frieren.sh package` | Universal Release DMG in `dist/`, ad-hoc signed. Checks hardened runtime and entitlements. |
| `./frieren.sh release` | **Uploads to Apple's notary service.** Developer ID signing and notarization; see `docs/release.md`. Never run it without being asked. |

## Where things are

| Path | Responsibility |
| --- | --- |
| `Island/App/AppEnvironment.swift` | Composition root. The only place that chooses real or fake services, and the only place that connects the window layer to the features. |
| `Island/App/LaunchConfiguration.swift` | Launch arguments. `--ui-testing` or `--demo-data` selects fakes everywhere. |
| `Island/App/StatusItemController.swift`, `SettingsWindowController.swift` | The menu bar icon and the settings window, both plain AppKit. |
| `Config/Island.entitlements` | The one entitlement: Apple Events, for Spotify under the hardened runtime. |
| `Island/App/IslandRootView.swift` | The island's shell: the header (the module dock, and the collapsed live activity) and the selected module's content. |
| `Island/Features/Timer/` | `TimerStore` (dates, not ticks; an injected clock for tests) and `TimerTabView` (setup with the hours/minutes editor, countdown, ring, outline stroke). |
| `Island/Windowing/IslandLayout.swift` | Pure placement maths for any display shape: the body's frame per state and tab, and which header side and slot a point is over. |
| `Island/Windowing/IslandState.swift` | Collapsed / peek / pinned state machine, and `ModuleArrangement` (which module sits in which header slot). Decides hover from the pointer's position. |
| `Island/Windowing/IslandPanelController.swift` | The `NSPanel`: position, focus, dismissal monitors, pointer tracking. Knows nothing about features. |
| `Island/Shared/DesignTokens.swift` | The whole visual system: colours, type scale, radii, motion. |
| `Island/Features/Clipboard/ClipboardMonitor.swift` | Pasteboard polling and every permission rule. |
| `Island/Features/Spotify/AppleScriptSpotifyController.swift` | The one AppleScript, reply parsing, error mapping. |

## Rules

- **Tests never touch the real clipboard or the real Spotify.** New platform access goes behind a protocol with a fake, and is chosen in `AppEnvironment`.
- **Views don't poll or persist.** They read `@Observable` stores and call them.
- **Views take every colour, font size, radius and animation from `DesignTokens`.** No literal colours or one-off sizes in a view. Surfaces start `contentInset` from the island's edge, text 10 pt further in.
- **Nothing may be reachable by pointer only.** A control that appears on hover also appears on keyboard focus and has an accessibility action.
- **`Windowing/` must not import or name feature types.** The controller takes an opaque `AnyView`.
- **No private APIs, no Accessibility or Screen Recording permission, no synthesised keystrokes.**
- **Never bypass a denied clipboard read, and never re-prompt after a refusal.** The rules are in `PollingClipboardMonitor.poll()` and each has a test.
- **Never launch Spotify except from `launch()`**, which only the Open Spotify button calls.
- **Nothing user- or Spotify-controlled goes into AppleScript source.** Commands and numbers travel as `argv`.

## Gotchas

- **Adding files needs no project edit.** The targets use folder-synchronised groups. `Island.xcodeproj/project.pbxproj` is hand-written; keep it that way unless a setting changes.
- **Launch with `open`, not the binary.** macOS attributes permission prompts to the launching app. `./frieren.sh run` does this correctly.
- **Spotify's scripting dictionary is wrong about units.** `duration` is milliseconds, `player position` is seconds. Volume writes of 1–99 store one less than asked. All three are handled and tested; re-verify if Spotify updates.
- **The window never changes size.** It is as big as the tallest expanded island and mostly transparent; macOS passes clicks and hover through transparent pixels. Opening, closing and switching tab only animate the shape drawn inside it. Resizing the window around the animation is what made the island jump, so don't bring it back.
- **The header's icons stay put.** Each sits a fixed distance from the island's outer edge in both states, and the title grows inward from it. Header content that is inserted or removed mid-animation gets placed at the wrong spot for a frame.
- **The panel takes keyboard focus only when pinned.** A hover peek must stay focus-free. To hand focus back on collapse the panel is ordered out and straight back in, because a non-activating panel gives up key status no other way.
- **`needsPanelToBecomeKey` is overridden to false on the hosting view.** Otherwise a click on some SwiftUI content took focus on mouse-down, which pinned the island, and the same click's mouse-up then toggled it shut.
- **Hover is decided from where the pointer is, not from events.** The panel's `NSTrackingArea` (`.activeAlways`, since Island is never the active app) only says "the pointer moved"; `IslandState.pointerMoved()` compares the position with the island's body and header areas. Never read `event.trackingArea` in `mouseMoved`: it raises an exception.
- **A view at opacity 0 leaves the accessibility tree.** The clipboard rows' hover buttons do this, which is why the row carries Pin and Delete accessibility actions.
- **Clipboard rows are one `ForEach`.** With one per section, a row moving between them kept its old accessibility value and action names.
- **Adding a module:** a case in `IslandTab` (its order is the dock's order), a content height in `IslandMetrics.contentHeights`, a glyph and spoken label in `IslandHeader`, and its view in `IslandRootView`'s switch. Header slots are `DesignTokens.headerSlotWidth` wide; the view and `IslandPlacement.headerSlot` both use it, so hover follows.
- **Live activities:** `IslandState.liveModule` names the module that fills the collapsed island (today only a running timer). Opening without aiming at a module goes there.
- **`present(_:)` opens without focus and holds** until the pointer has been over the island, so a pointer resting in the window's transparent area can't close an alarm the user hasn't seen.
- **Escape while a timer segment is selected** goes to the content (`IslandState.contentTakesEscape`), and only the next Escape closes the island.
- **Don't clamp an `@Observable` property in its own `didSet`.** Assigning to it there calls the setter again and recurses until the stack overflows. Clamp in a computed property over private storage, as `TimerStore.length` does.
- **Don't bring back `MenuBarExtra(isInserted:)`.** Binding it put SwiftUI into an endless main-menu rebuild as soon as the island took keyboard focus. The menu bar icon is an `NSStatusItem` for that reason, and the app's only SwiftUI scene is an unused `Settings` with its commands removed.
- **Password managers' copies are skipped by pasteboard type** (`PasteboardMarker`), checked before the text is read.
- **Closed source.** `LICENSE` is a proprietary notice; never add code under a licence that requires publishing source.
- **Check accessibility without a pointer.** `AXUIElementCreateApplication` on the running demo app reads the tree and can press any element, even with the screen locked.
- **Behind the lock screen, window bounds look wrong.** macOS scales everything to about 90%, and `CGWindowList` reports the scaled bounds. Trust the `reposition:` line in `./frieren.sh logs` instead.
- **Unit tests run inside the app.** `LaunchConfiguration.isRunningUnitTests` makes the host build nothing, so tests construct their own `AppEnvironment`.
- **`SwiftDataClipboardRepository.setPinned` prunes using the real clock.** Tests that pin entries must use near-current dates, or the entries are pruned as older than 30 days.
