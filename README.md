# Island

A small native macOS utility that puts a Dynamic Island-style control surface at the top of your screen. It holds three modules: a clipboard history, a timer, and controls for the Spotify desktop app.

On a Mac with a notch it fuses with the notch. On any other display it floats as a capsule under the menu bar.

| Collapsed, beside a notch | Collapsed, no notch |
| --- | --- |
| ![Collapsed beside a notch](docs/screenshots/collapsed-notched.png) | ![Collapsed floating capsule](docs/screenshots/collapsed-notchless.png) |

| Clipboard | Spotify |
| --- | --- |
| ![Clipboard tab](docs/screenshots/clipboard-notchless.png) | ![Spotify tab](docs/screenshots/spotify-notchless.png) |

| Timer, running | Timer, collapsed beside a notch |
| --- | --- |
| ![Timer running](docs/screenshots/timer-running-notchless.png) | ![Collapsed timer](docs/screenshots/collapsed-timer-notched.png) |

Every state, including the empty and error ones, is in [docs/screenshots/](docs/screenshots/).

## How it behaves

- **The header is the module dock.** Open, it shows an icon for every module, split around the notch: Clipboard and Timer on the left, Spotify on the right. The selected one is filled. Closed, each side shows only its outermost module (Clipboard left, Spotify right), so the closed island stays as quiet as before. With more modules the halves just grow; beside a notch there's room for three a side.
- **A running timer is a live activity.** It takes over both sides of the closed island: an orange ring on the left and the countdown on the right. Hovering or clicking anywhere on it opens the timer.
- **Hover** over the island and it opens as a peek, on the module you hovered. Rest on another module's icon and the peek follows. Move away and it closes. A peek never takes keyboard focus, so drifting over it while you type costs you nothing.
- **Click** a module, or the middle of the header, and it stays open with keyboard focus until you press Escape, click somewhere else, or click the middle of the header again. Clicking into the search field does the same.
- In the Clipboard tab, a row's pin and delete buttons appear when the pointer or keyboard focus is on it. VoiceOver offers them as actions on the row.
- Clicking a clipboard entry copies it back to the clipboard. Island never pastes for you.
- **Timer.** Set it with the presets, the − and + buttons (a minute each), or by editing the hours and minutes. Click a segment to select it; its digits turn orange. Type digits (they move from hours to minutes on their own), use the arrow keys, or scroll over a segment without clicking. Return starts; Escape or a click on empty space deselects, and a second Escape closes the island. While it runs you get pause, cancel, the time it will ring, and an orange stroke around the island's edge that empties as time runs out. Timers go up to 23 h 59 min.
- When a timer finishes, the island opens on it by itself, without taking keyboard focus, and plays the system's Glass sound once. It stays open until you click anywhere, press Dismiss, or move onto it and away.
- It has no Dock icon. A menu bar icon offers **Show Island**, **Hide Island**, **Settings…** and **Quit Island**. You can turn the icon off in Settings; right-clicking the island then gives you Settings and Quit, and opening Island again from Spotlight or Finder brings back a hidden island.
- Settings also has **Open Island at login**.

## Requirements

- macOS 15.4 or newer. The clipboard code uses the pasteboard privacy APIs added in 15.4.
- Xcode 16.3 or newer to build. Developed with Xcode 26.6 on macOS 26.6.
- The Spotify desktop app, for the Spotify tab. Without it the tab says so.

There are no third-party dependencies.

## Build and run

Everything goes through one script:

```bash
./frieren.sh setup                    # once: checks Xcode, creates .env.deploy
./frieren.sh run                      # build, then launch for real
./frieren.sh run --demo-data          # launch with fake data; touches neither your clipboard nor Spotify
./frieren.sh stop
./frieren.sh status
./frieren.sh logs                     # follow Island's messages in the system log
./frieren.sh package                  # universal Release DMG in dist/, ad-hoc signed, for testing
./frieren.sh release                  # signed, notarized DMG for customers (docs/release.md)
./frieren.sh help
```

Or open `Island.xcodeproj` and run the `Island` scheme. The equivalent raw commands:

```bash
xcodebuild -project Island.xcodeproj -scheme Island -destination 'platform=macOS' build
xcodebuild -project Island.xcodeproj -scheme Island -destination 'platform=macOS' test
```

Launch it with `./frieren.sh run` or from Finder, not by running the binary from a terminal. macOS attributes permission prompts to whichever app started the process, so a terminal launch asks whether *your terminal* may control Spotify.

### Launch arguments

| Argument | Effect |
| --- | --- |
| `--demo-data` | Fake clipboard and Spotify with fixed demo content. In-memory storage, throwaway preferences. |
| `--ui-testing` | The same isolation, starting empty. Used by the UI tests. |
| `--simulate-display=notchless\|notched\|external` | Lay out for a fixed display shape instead of the real one. |
| `--demo-clipboard=populated\|empty\|onboarding\|paused\|needs-permission\|denied` | Start the Clipboard tab in a given state. |
| `--demo-spotify=playing\|paused\|stopped\|not-running\|not-installed\|denied\|error` | Start the Spotify tab in a given state. |
| `--demo-timer=idle\|running\|paused\|finished` | Start the timer in a given state. `running` is 13:12 left of 15 minutes; `finished` rings just after launch. |

Either of the first two swaps every platform adapter for a fake. Only a plain launch uses the real clipboard and the real Spotify.

## Permissions

Island asks for two permissions, each the first time it's needed. It asks for nothing else: no Accessibility, no Screen Recording, no Input Monitoring.

### Clipboard

Capture is **off until you turn it on** in the Clipboard tab.

Since macOS 15.4 the system alerts you when an app reads the clipboard on its own initiative, and a clipboard history has to do exactly that. The first read shows the alert. For automatic history, set Island to **Always Allow** in System Settings → Privacy & Security → Paste from Other Apps. Island appears in that list only after it has triggered the alert once.

What Island does with each setting:

| Setting | Behaviour |
| --- | --- |
| Always Allow | Captures silently. |
| Ask | macOS prompts on each new copy. Decline once and Island stops reading until you press **Try Again** or switch to Always Allow. It doesn't keep prompting. |
| Always Deny | Never reads. The tab explains why and how to change it. |

Before reading under Ask, Island uses the system's detection API to check that the clipboard holds text or a link, so copying an image or a file never triggers the alert.

Copies that another app marks as private or temporary are never stored. Password managers such as 1Password, Bitwarden and KeePassXC mark passwords and one-time codes this way, following the [nspasteboard.org](http://nspasteboard.org) convention.

Only plain text and `http`/`https` links are stored, in `~/Library/Application Support/Island/Clipboard.store`. Nothing leaves the Mac. Island keeps the newest 100 unpinned entries for 30 days; pinned entries stay until you unpin or delete them. Copies over 1 MB are skipped rather than truncated.

Beyond those markers, Island doesn't try to recognise passwords or other secrets. A secret copied from an app that doesn't mark it is stored like anything else. Use **Pause** before handling secrets, and **Clear** to wipe the history.

### Spotify

The first time Island talks to Spotify, macOS asks whether Island may control it. Choose **Allow**. To change it later: System Settings → Privacy & Security → Automation → Island → Spotify.

Island controls Spotify through the desktop app's AppleScript interface. There is no Spotify account sign-in, no Web API, and no network access beyond loading album art.

Island never launches Spotify by itself. Reading status only happens when Spotify is already running, and the **Open Spotify** button is the only thing that starts it.

The volume slider is Spotify's own volume, not the system volume.

## Testing

```bash
./frieren.sh test unit      # 172 tests, about 15 seconds, nothing appears on screen
./frieren.sh test ui        # drives the real island with the mouse and keyboard
./frieren.sh test           # both
./frieren.sh screenshots    # render every state to artifacts/screenshots/
```

No automated test reads the real clipboard or talks to the real Spotify. Unit tests use `FakePasteboard`, `FakeSpotifyController` and in-memory SwiftData. UI tests launch the app with `--ui-testing`, which selects the same fakes. A unit test asserts that this mode never builds the real adapters.

### UI tests need a one-time setup

UI tests can't start until macOS allows UI automation. Once, in a terminal:

```bash
sudo automationmodetool enable-automationmode-without-authentication
```

Without it, `xcodebuild` stops at a password prompt, or fails outright if the screen is locked. The UI tests take over the pointer and keyboard for a few minutes, so don't run them while you're working.

### Screenshots

- `./frieren.sh screenshots` renders the real views off screen: 26 images covering the collapsed island on each display profile, every module, the timer in each state, and every empty and error state. The checked-in copies are in `docs/screenshots/`.
- The UI tests attach their own screenshots to the test results. After a UI run, the same command exports them to `artifacts/ui-screenshots/`.

## Project layout

```
Config/                entitlements
Island/
  App/                 lifecycle, menu-bar entry, composition root, launch arguments, demo data
  Windowing/           the panel, display geometry, placement maths, interaction state
  Features/Clipboard/  model, repository, pasteboard adapters, monitor, store, view
  Features/Spotify/    AppleScript adapter, fake, playback model, store, view
  Persistence/         the SwiftData container
  Shared/              design tokens and reusable components
IslandTests/           unit tests and off-screen snapshot renders
IslandUITests/         end-to-end UI tests
frieren.sh             the one entrypoint
docs/                  release runbook, privacy policy draft, screenshots
```

Every platform integration sits behind a protocol, and `AppEnvironment` is the only place that picks an implementation:

| Protocol | Real | Fake |
| --- | --- | --- |
| `DisplayLayoutProviding` | `ScreenDisplayLayoutProvider` | `SimulatedDisplayLayoutProvider` |
| `PasteboardAccessing` | `SystemPasteboard` | `FakePasteboard` |
| `ClipboardRepository` | `SwiftDataClipboardRepository` (on disk) | the same, in memory |
| `ClipboardMonitoring` | `PollingClipboardMonitor` | the same, over `FakePasteboard` |
| `SpotifyControlling` | `AppleScriptSpotifyController` | `FakeSpotifyController` |

The project uses Xcode's folder-synchronised groups, so adding a Swift file to one of these folders adds it to the build with no project-file edit.

## What was verified, and what wasn't

Last verified 2026-12-09 on a 15-inch MacBook Air (notched, 1710 × 1107 points), macOS 26.6, Xcode 26.6, Spotify 1.3.9.

| Check | Result |
| --- | --- |
| Clean build | Passes, no warnings from project code. |
| Unit tests | 172 pass. |
| Timer and module dock in the running app | Verified through the accessibility tree and key presses sent only to Island's own process, never the app in front: the dock, presets, typing into the hours and minutes, arrows, Return, Escape to deselect then close, pause, resume, cancel, the live activity when closed, a finished timer opening the island and staying open while the pointer moves elsewhere, and Dismiss. A 23:59:59 countdown clears the real notch. About 5% CPU with a 25-minute timer open. |
| **Scrolling over a timer segment** | **Built, not tried.** It needs a real scroll wheel or trackpad. |
| Release build | Universal (Apple silicon and Intel), hardened runtime, Apple Events entitlement. Reads and controls the real Spotify. |
| Notarized release | **Not run.** Needs an Apple Developer account; see docs/release.md. |
| Open at login, menu bar icon off, right-click menu | **Built, not tried by hand.** |
| Off-screen renders of all 26 states | Generated and reviewed by eye. |
| Placement on the real notched display | Verified. Flush with the top, 33 pt tall (the real safe-area inset), centred on the notch at x = 855.5. The notch is half a point off the screen's centre, and Island follows the notch. |
| Showing the island doesn't activate the app | Verified. The frontmost app was unchanged after launch. |
| Real Spotify adapter: status read | Verified against the running app. Units confirmed: position in seconds, duration in milliseconds. |
| Real Spotify adapter: seek and volume | Verified by writing back current values. Found and fixed the volume off-by-one below. |
| Arguments can't inject script | Verified. A hostile argument is rejected as a non-integer and nothing runs. |
| Hover, click, Escape and click-outside on the real panel | Verified with real pointer and key events in demo mode, recorded and reviewed frame by frame. A peek is fully open within about 200 ms of the pointer arriving, follows it to the other tab, and closes on leaving. A click pins; Escape, a click elsewhere, and a second click on the header's middle each close it. The app in front never changed. |
| Clicking through the window's transparent area | Verified. Clicks and hover reach the app underneath. |
| Accessibility tree | Verified by reading it directly: every control has a role and a label, sliders report "70 percent" and "0:42", and a row's Pin, Unpin and Delete actions work and update its state. |
| **UI tests** | **Compiled, never run.** macOS's Automation Mode is off on this Mac and turning it on needs the owner's password. Expect some to need adjusting on their first real run. |
| **VoiceOver and Full Keyboard Access, used by a person** | **Not verified.** Only the tree they read from was checked. |
| **Clipboard permission prompt and the Ask / Always Allow / Always Deny settings** | **Not verified live.** Needs a person to answer the system alert. |
| **Spotify Automation consent prompt and denial** | **Not verified live.** Same reason. |
| **Play/pause, next and previous against real Spotify** | **Not run**, to avoid changing what was playing. |
| **Full-screen Spaces, sleep and wake, external display** | **Not verified.** |

### Manual checks still to do

1. After pinning the island and pressing Escape, keep typing in the app you were in. The keystrokes should land there.
2. Turn on Keyboard navigation in System Settings, pin the Clipboard tab, and Tab through it. A focused row should show its pin and delete buttons.
3. In the Clipboard tab, turn on history. Copy some text in another app and answer the alert. Try Ask, Always Allow and Always Deny.
4. With Spotify playing, open the Spotify tab and answer the Automation prompt. Try play/pause, next, previous, seek and volume.
5. Quit Spotify and confirm Island shows **Spotify isn't running** and doesn't relaunch it.
6. Put an app in full screen, and sleep and wake the Mac, and check the island is where it should be.

## Decisions that differ from the v1 spec

- **Hover expands.** The spec said hover should only highlight. Changed at Peter's request on 2026-12-08. Hover opens a peek that takes no keyboard focus; a click pins.
- **Size beside a notch comes from the notch.** The spec's 280 × 44 is used for the floating capsule. Beside a notch the island is the notch's width plus 64 pt each side, and the notch's height.
- **Each tab has its own height.** The spec's 420 × 300 became 420 wide with the header plus 276 pt for Clipboard, 112 pt for the timer and 150 pt for Spotify. The player needs less room than a list, and the island resizes between them.
- **A floating capsule stays out of full-screen Spaces.** It would cover the full-screen app's own controls. Beside a notch the island sits in the menu-bar band, so it does follow you into full screen.
- **Clear removes pinned entries too**, after a confirmation that says so. A clear that left things behind would be a poor privacy control.
- **Sold directly, not through the Mac App Store.** Not sandboxed: the sandbox forbids the `osascript` that Spotify control runs. Release builds use the hardened runtime and are notarized, which is what Gatekeeper requires outside the App Store.

## Known limitations

- **Permissions may be asked again after a rebuild.** Development builds are ad-hoc signed, and macOS ties clipboard and Automation permission to the signature. Releases signed with Developer ID keep their permissions across updates.
- **Beside a notch the island covers part of the menu bar.** 64 pt each side while collapsed, and 420 pt in all while open. If your menus or status icons reach the notch, the ones nearest it sit under the island.
- **Hovering near the notch opens the island.** The dwell is 50 ms, short enough to feel immediate. A pointer crossing at speed doesn't trigger it, but one moving slowly along the menu bar will. There's no setting to slow it down or turn hover off yet.
- **One island, on the primary display.** There's no display picker.
- **Modules can't be hidden or reordered yet.** All three are always in the dock.
- **A timer doesn't survive quitting Island.** It lives in memory; the length you last set is remembered.
- **Spotify volume 99 isn't reachable.** Spotify stores one less than it's told for 1–99, so Island asks for one more. That makes every other value exact and turns 99 into 100.
- **Spotify Connect.** When playback is on another device, the desktop app may report incomplete metadata. Island shows what it's given and never fills in gaps.
- **Simulated display profiles test the layout maths only.** They aren't proof of behaviour on hardware that wasn't tested: an external monitor, or a notchless Mac.
- **Text and links only.** Images and files aren't captured.
