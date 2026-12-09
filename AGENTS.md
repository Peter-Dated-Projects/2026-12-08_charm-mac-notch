# Island

A native macOS menu-bar utility: a Dynamic Island-style floating panel with two modules, clipboard history and Spotify control. Swift, SwiftUI for views, AppKit for the window. No third-party dependencies, no backend.

The product spec is the Notion page "macOS Floating Island — Clipboard & Spotify" and its phase pages. [README.md](README.md) covers behaviour, permissions, what has and hasn't been verified, and where the build departs from the spec. Read its "What was verified" table before trusting any behaviour that isn't unit-tested.

## Commands

Use `./frieren.sh`. It is the only entrypoint; `scripts/` does not exist and shouldn't be added as an alternative.

| Command | What it does |
| --- | --- |
| `./frieren.sh run [args]` | Build and launch. `--demo-data` uses fakes. |
| `./frieren.sh stop` / `status` / `logs` | Manage the running app. |
| `./frieren.sh test unit` | 141 tests, ~15 s, nothing on screen. Run this after every change. |
| `./frieren.sh test ui` | Drives the real pointer and keyboard. Needs UI automation enabled (README, "Testing"). |
| `./frieren.sh screenshots` | Renders all 19 states to `artifacts/screenshots/`. Look at them after any view change. |

## Where things are

| Path | Responsibility |
| --- | --- |
| `Island/App/AppEnvironment.swift` | Composition root. The only place that chooses real or fake services, and the only place that connects the window layer to the features. |
| `Island/App/LaunchConfiguration.swift` | Launch arguments. `--ui-testing` or `--demo-data` selects fakes everywhere. |
| `Island/App/IslandRootView.swift` | The island's shell: header (two hit targets that double as tabs) and tab content. |
| `Island/Windowing/IslandLayout.swift` | Pure placement maths for any display shape. |
| `Island/Windowing/IslandState.swift` | Collapsed / peek / pinned state machine and hover timing. |
| `Island/Windowing/IslandPanelController.swift` | The `NSPanel`: frame, focus, dismissal monitors, pointer tracking. Knows nothing about features. |
| `Island/Features/Clipboard/ClipboardMonitor.swift` | Pasteboard polling and every permission rule. |
| `Island/Features/Spotify/AppleScriptSpotifyController.swift` | The one AppleScript, reply parsing, error mapping. |

## Rules

- **Tests never touch the real clipboard or the real Spotify.** New platform access goes behind a protocol with a fake, and is chosen in `AppEnvironment`.
- **Views don't poll or persist.** They read `@Observable` stores and call them.
- **`Windowing/` must not import or name feature types.** The controller takes an opaque `AnyView`.
- **No private APIs, no Accessibility or Screen Recording permission, no synthesised keystrokes.**
- **Never bypass a denied clipboard read, and never re-prompt after a refusal.** The rules are in `PollingClipboardMonitor.poll()` and each has a test.
- **Never launch Spotify except from `launch()`**, which only the Open Spotify button calls.
- **Nothing user- or Spotify-controlled goes into AppleScript source.** Commands and numbers travel as `argv`.

## Gotchas

- **Adding files needs no project edit.** The targets use folder-synchronised groups. `Island.xcodeproj/project.pbxproj` is hand-written; keep it that way unless a setting changes.
- **Launch with `open`, not the binary.** macOS attributes permission prompts to the launching app. `./frieren.sh run` does this correctly.
- **Spotify's scripting dictionary is wrong about units.** `duration` is milliseconds, `player position` is seconds. Volume writes of 1–99 store one less than asked. All three are handled and tested; re-verify if Spotify updates.
- **The window is resized around the animation, not with it.** Expanding grows the panel first and flips `isPresentedExpanded` on the next run-loop turn; collapsing shrinks it after the animation. Changing that order makes the island visibly slide.
- **The panel takes keyboard focus only when pinned.** A hover peek must stay focus-free. To hand focus back on collapse the panel is ordered out and straight back in, because a non-activating panel gives up key status no other way.
- **Hover uses two signals, and neither is trusted alone.** The panel's own `NSTrackingArea` (`.activeAlways`, since Island is never the active app) reports enter and exit. SwiftUI `onHover` only reports which header area is under the pointer. `IslandState` checks the real pointer position before opening or closing a peek, because a panel resizing under a still pointer emits both events.
- **Behind the lock screen, window bounds look wrong.** macOS scales everything to about 90%, and `CGWindowList` reports the scaled bounds. Trust the `reposition:` line in `./frieren.sh logs` instead.
- **Unit tests run inside the app.** `LaunchConfiguration.isRunningUnitTests` makes the host build nothing, so tests construct their own `AppEnvironment`.
- **`SwiftDataClipboardRepository.setPinned` prunes using the real clock.** Tests that pin entries must use near-current dates, or the entries are pruned as older than 30 days.
