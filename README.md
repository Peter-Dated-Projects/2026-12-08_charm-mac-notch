# Charm Notch

A small native macOS utility that puts a Dynamic Island-style control surface at the top of your screen. It holds four modules: Files, a shelf you drop files and GIFs on to keep them handy; a timer; Voice, which records voice notes and transcribes them on your Mac; and controls for the Spotify desktop app.

On a Mac with a notch it fuses with the notch. On any other display it floats as a capsule under the menu bar.

| Collapsed, beside a notch | Collapsed, no notch |
| --- | --- |
| ![Collapsed beside a notch](docs/screenshots/collapsed-notched.png) | ![Collapsed floating capsule](docs/screenshots/collapsed-notchless.png) |

| Files | GIFs |
| --- | --- |
| ![Files pane](docs/screenshots/files-notchless.png) | ![GIFs pane](docs/screenshots/gifs-notchless.png) |

| Spotify | Voice notes |
| --- | --- |
| ![Spotify tab](docs/screenshots/spotify-notchless.png) | ![Voice notes](docs/screenshots/voice-notes.png) |

| Timer, running | Timer, collapsed beside a notch |
| --- | --- |
| ![Timer running](docs/screenshots/timer-running-notchless.png) | ![Collapsed timer](docs/screenshots/collapsed-timer-notched.png) |

Every state, including the empty and error ones, is in [docs/screenshots/](docs/screenshots/).

## How it behaves

- **The header is the module dock.** Open, it shows an icon for every module, split around the notch: Files and Timer on the left, Voice and Spotify on the right. The selected one is filled. Closed, each side shows only its outermost module (Files left, Spotify right), so the closed island stays as quiet as before. With more modules the halves just grow; beside a notch there's room for three a side.
- **A running timer is a live activity.** It takes over both sides of the closed island: an orange ring on the left and the countdown on the right. Hovering or clicking anywhere on it opens the timer.
- **Hover** over the island and it opens as a peek, on the module you hovered. Rest on another module's icon and the peek follows. Move away and it closes. A peek never takes keyboard focus, so drifting over it while you type costs you nothing.
- **Tab and Shift-Tab** move to the next or previous module while the island has keyboard focus (after a click), wrapping at the ends. While a timer segment is selected, Tab stays with the timer.
- **Click** a module, or the middle of the header, and it stays open with keyboard focus until you press Escape, click somewhere else, or click the middle of the header again.
- **Panes.** A module can have more than one pane. Files has two, **Files** and **GIFs**. Swipe sideways with two fingers on a trackpad to move between them, or click along the bottom: the pane you're on is a pill with its name, and each other pane is a dot. They're all buttons, so the keyboard reaches every pane too. The island remembers each module's pane while it runs.
- **GIFs.** Drop GIFs on the GIFs pane to keep them in a scrolling grid, five to a row. Visible tiles play small, silent previews as you scroll. Tiles stop when they leave the viewport; with Reduce Motion enabled, they stay still. Click to copy or drag into a message to share the stored GIF, not the preview. Copy puts both the file and the GIF data on the clipboard; whether it autoplays depends on the receiving app. Show in Finder and Remove are in the right-click menu, and Remove also appears on hover or focus. The pane takes only GIFs, including from a web page when the browser hands over the GIF itself.
- **Files.** Drag files or folders onto the island, even while it's closed: it opens on Files and outlines itself while you're over it. A drop goes to the pane on show; drag over a pane's dot to switch to it mid-drag. Drop, and they're kept until you remove them. Drag one out to use it anywhere, or click it to open it. A row's Show in Finder, Copy and Remove buttons appear when the pointer or keyboard focus is on it, and VoiceOver offers them as actions on the row. Copy puts the file itself on the clipboard, so you can paste it into Finder or a message. **Add…** opens a file picker, for the keyboard.
- **Timer.** Set it with the presets, the − and + buttons (a minute each), or by editing the hours and minutes. Click a segment to select it; its digits turn orange. Type digits (they move from hours to minutes on their own), use the arrow keys, or scroll over a segment without clicking. Return starts; Escape or a click on empty space deselects, and a second Escape closes the island. While it runs you get pause, cancel, the time it will ring, and an orange stroke around the island's edge that empties as time runs out. Timers go up to 23 h 59 min.
- **Voice.** Press **Record** and speak. While it records, the island stays open on Voice and a pixelated glow rises along its bottom edge with your voice (VoiceGlowKit from Libraries.dev, broken into dithered cells by a small Metal shader). The words appear as you speak: every 1.5 s the audio since the last pause-aligned cut (at most 25 s) is transcribed again on your Mac with Cohere Transcribe 2.0 Nano. Stop finishes the last stretch, with a progress bar and the text writing itself out, and keeps the note at the top of a list. **Auto-copy** beside Record is on by default (green) and copies only the finished note to the clipboard. Turn it off (grey) to keep your existing clipboard contents; you can still click any note to copy it. The red cross discards a recording. Closed, a recording is a live activity: the elapsed time on the left, a red mic on the right. A recording stops itself after 15 minutes. Only the text is kept, in `~/Library/Application Support/Island/VoiceNotes/notes.json`; the audio is thrown away. English only for now.
- **Push to talk.** In **Settings → Voice**, turn on **Enable push-to-talk shortcut** (left Command + left Option by default). Hold it in any app to record; release it to stop the mic and transcribe. Keyboard focus stays in your app. Pressing another key while holding discards the recording, and turning the shortcut off mid-hold stops and keeps it. To change it, click the shortcut, hold any keys you like (up to three, modifiers included, left and right counted separately), and release them all. Caps Lock can't be used because it toggles rather than holds. One regular key with ⌘⌥⇧⌃ (such as ⌘`) is registered with macOS: no permission, and the keys don't reach other apps, but either side's modifier works. Anything else, including the default, Fn/Globe, modifiers only or several regular keys, needs **Input Monitoring**; Settings offers a permission button when needed. Charm Notch only listens for those, so their keys still reach the app you're in, and Fn/Globe keeps its macOS action unless you set **Press 🌐 key to** to **Do Nothing**. In Voice, holding **Return** on **Record** works the same way, and clicking Record and Stop still works. **Open notch while transcribing** is on by default; turn it off if Voice shouldn't open automatically when live transcription or the final pass begins.
- **Auto-paste and microphone.** In **Settings → Voice**, **Paste transcripts into the app you're in** (off by default) copies each finished transcript and presses ⌘V in the app in front; turning it on asks for Accessibility, and turning it off stops pasting straight away. **Microphone** picks which input to record from; **System default** follows macOS, and a chosen mic that's unplugged falls back to the default.
- **The model's state** sits under the notes and beside the timer while recording: grey when not loaded, amber and pulsing with a seconds count while loading, green with the memory it added once loaded. Click it for details and Load or Unload. Charm Notch itself grows by about 20 MB; macOS's Neural Engine service holds the weights, outside the app.
- **The speech model** isn't bundled. The first time, Voice offers a one-time 530 MB download from Hugging Face (FluidInference's Core ML export, pinned to one revision, each file's size checked), into `~/Library/Application Support/Island/Models/`. It runs on the Neural Engine through Core ML, with no third-party runtime. The first transcription after installing compiles the model for the Neural Engine, which took 25 s on an M-series Mac; Charm Notch starts that as you begin recording.
- When a timer finishes, the island opens on it by itself, without taking keyboard focus, and plays the system's Glass sound once. It stays open until you click anywhere, press Dismiss, or move onto it and away.
- It has no Dock icon. A menu bar icon offers **Show Charm Notch**, **Hide Charm Notch**, **Settings…** and **Quit Charm Notch**. You can turn the icon off in Settings; right-clicking the island then gives you Settings and Quit, and opening Charm Notch again from Spotlight or Finder brings back a hidden island.
- Settings also has **Open Charm Notch at login**.

## Requirements

- macOS 15.4 or newer.
- Xcode 16.3 or newer to build. Developed with Xcode 26.6 on macOS 26.6.
- The Spotify desktop app, for the Spotify tab. Without it the tab says so.
- Xcode's Metal toolchain (`./frieren.sh setup` installs it), for the voice glow's shaders.

One dependency: VoiceGlowKit from [Libraries.dev](https://github.com/Jakubantalik/Libraries.dev) (MIT), tracked on its `main` branch through Swift Package Manager. Licence notices are in `Island/Acknowledgements.txt`, which ships in the app.

## Build and run

Everything goes through one script:

```bash
./frieren.sh setup                    # once: checks Xcode, creates .env.deploy
./frieren.sh run                      # build, then launch for real
./frieren.sh run --demo-data          # launch with fake data; touches neither your files nor Spotify
./frieren.sh stop
./frieren.sh status
./frieren.sh logs                     # follow Charm Notch's messages in the system log
./frieren.sh package                  # universal Release DMG in dist/, signed with the sign-key certificate
./frieren.sh release                  # signed, notarized DMG for customers (docs/release.md)
./frieren.sh update-key               # once: create the update signing key (docs/release.md, "Updates")
./frieren.sh publish "What's new"     # build, sign and publish a GitHub release installed copies update to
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
| `--demo-data` | Fake Spotify and five demo files, kept in a throwaway folder. Throwaway preferences. |
| `--ui-testing` | The same isolation, starting empty. Used by the UI tests. |
| `--simulate-display=notchless\|notched\|external` | Lay out for a fixed display shape instead of the real one. |
| `--demo-files=populated\|empty` | Start with or without the demo files. |
| `--demo-spotify=playing\|paused\|stopped\|not-running\|not-installed\|denied\|error` | Start the Spotify tab in a given state. |
| `--demo-timer=idle\|running\|paused\|finished` | Start the timer in a given state. `running` is 13:12 left of 15 minutes; `finished` rings just after launch. |

Either of the first two swaps every platform adapter for a fake. Only a plain launch uses your real Files folder and the real Spotify.

## Links and Raycast

Charm Notch handles `charmnotch://` URLs, so Raycast, Shortcuts, a script or `open` in Terminal can drive it. Any app or web page can open these links, so none of them add, open or remove files, and none launch Spotify.

| URL | Does |
| --- | --- |
| `charmnotch://open` | Opens the island on the live or last-used module. It doesn't take keyboard focus, and closes on a click elsewhere or once the pointer has been over it and left |
| `charmnotch://open/files` (or `timer`, `spotify`) | Opens it on that module |
| `charmnotch://timer/start?minutes=25` | Starts the timer. Whole minutes, 1 to 1439. Without `minutes`, the remembered length |
| `charmnotch://timer/pause`, `resume`, `cancel` | The same as the timer's buttons |
| `charmnotch://spotify/playpause`, `next`, `previous` | Spotify playback, only if Spotify is already running |
| `charmnotch://show`, `hide`, `settings` | The same as the menu bar items |

Anything else is ignored and logged. `open -g` sends a link without bringing Charm Notch to the front.

`raycast/` is a Raycast extension built on these links: **Charm Notch** (every action in one list; type a number to start a timer that long), **Files**, **Start Timer** (takes minutes), **Play or Pause Spotify**, **Next Track** and **Previous Track**. To install it:

```sh
cd raycast
npm install
npm run dev     # registers it with Raycast; it stays installed after you stop this with Ctrl-C
npm test        # checks the minutes parsing
```

## Files

Each dropped item gets its own folder and keeps its filename, so two items with the same name don't collide. For the Files pane (`~/Library/Application Support/Island/Files/`), how it is kept depends on where it came from:

- **From the same disk** (almost everything): copied. APFS makes the copy as a clone, which is instant and takes no extra space, however big the file. A 2 GB file was "copied" in no measurable time with no change in free space. The clone only starts using space for the parts that change if you edit one side. Because it's a separate file, it stays when you move, rename or delete the original.
- **From another disk**, such as an external drive or a network share: linked, not copied, because there a copy would be real. A small arrow on the icon marks a link. It opens and drags out the original, and says **Not connected** while that disk is away.

The GIFs pane always keeps a local `.gif` in `~/Library/Application Support/Island/GIFs/`, even for imports from another disk. New imports use **Balanced** compression when it makes a worthwhile difference: fewer colors and frames, with the original dimensions, loop count, and playback duration. Small or unsuitable GIFs are copied unchanged. The original is never modified and existing shelf items aren't re-encoded automatically. A separate 160 × 160 video preview is cached when available; transparent tiles and items without a preview use the GIF itself for active playback. Previews are never shared.

To optimize an existing shelf from a checkout, run `./frieren.sh migrate-gifs`. It backs up the shelf to a randomly named `GIFs-backup-…` folder next to it before changing anything, keeps names and shelf order, and skips previously processed items and missing links. The backup is not cleared by the app.

Remove and **Clear** delete only Charm Notch's own copies, previews, and links, never the originals. Nothing expires: files stay until you remove them. Nothing leaves the Mac unless you share it.

## Permissions

Charm Notch asks for Automation when it first controls Spotify and microphone access when you first record. It asks for Accessibility only if you turn on **Paste transcripts into the app you're in** (Settings → Voice), so it can press ⌘V for you when a transcript finishes. It never asks for Screen Recording. Ordinary Voice shortcuts are registered with macOS without a permission. Only a requested Fn/Globe shortcut needs optional Input Monitoring; the app doesn't read typed text or keep keystrokes.

### Spotify

The first time Charm Notch talks to Spotify, macOS asks whether Charm Notch may control it. Choose **Allow**. To change it later: System Settings → Privacy & Security → Automation → Charm Notch → Spotify.

Charm Notch controls Spotify through the desktop app's AppleScript interface. There is no Spotify account sign-in, no Web API, and no network access beyond loading album art.

Charm Notch never launches Spotify by itself. Reading status only happens when Spotify is already running, and the **Open Spotify** button is the only thing that starts it.

The volume slider is Spotify's own volume, not the system volume.

## Testing

```bash
./frieren.sh test           # same as test unit: headless, about 15 seconds, nothing appears on screen
./frieren.sh test ui        # drives the real island with the mouse and keyboard
./frieren.sh test all       # both
./frieren.sh screenshots    # render every state to artifacts/screenshots/
```

No automated test touches your Files folder or talks to the real Spotify. The unit tests are a headless copy of the app: they build the real views in windows that are never shown, and `HeadlessDropTests` hands drags straight to the island's drop target, the way AppKit would, so dropping files is tested without moving the pointer. Unit tests use `FakeSpotifyController` and throwaway folders. UI tests launch the app with `--ui-testing`, which selects the same. A unit test asserts that this mode never uses the real folder or the real adapter.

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
  Features/Files/      the kept-files store and its view
  Features/Timer/      the timer store and its view
  Features/Spotify/    AppleScript adapter, fake, playback model, store, view
  Shared/              design tokens and reusable components
IslandTests/           unit tests and off-screen snapshot renders
IslandUITests/         end-to-end UI tests
raycast/               the Raycast extension (TypeScript), see "Links and Raycast"
frieren.sh             the one entrypoint
docs/                  release runbook, privacy policy draft, screenshots
```

Every platform integration sits behind a protocol, and `AppEnvironment` is the only place that picks an implementation:

| Protocol | Real | Fake |
| --- | --- | --- |
| `DisplayLayoutProviding` | `ScreenDisplayLayoutProvider` | `SimulatedDisplayLayoutProvider` |
| `SpotifyControlling` | `AppleScriptSpotifyController` | `FakeSpotifyController` |

Files need no protocol: `FilesStore` takes the folder it keeps files in, and test and demo launches hand it a throwaway one.

The project uses Xcode's folder-synchronised groups, so adding a Swift file to one of these folders adds it to the build with no project-file edit.

## What was verified, and what wasn't

Last verified 2026-12-09 on a 15-inch MacBook Air (notched, 1710 × 1107 points), macOS 26.6, Xcode 26.6, Spotify 1.3.9.

| Check | Result |
| --- | --- |
| Clean build | Passes, no warnings from project code. |
| Unit tests | 231 pass (one opt-in test, against the downloaded speech model, skips unless `TEST_RUNNER_COHERE_MODEL_DIR` is set; it passed on 2026-12-11). |
| Timer and module dock in the running app | Verified through the accessibility tree and key presses sent only to Charm Notch's own process, never the app in front: the dock, presets, typing into the hours and minutes, arrows, Return, Escape to deselect then close, pause, resume, cancel, the live activity when closed, a finished timer opening the island and staying open while the pointer moves elsewhere, and Dismiss. A 23:59:59 countdown clears the real notch. About 5% CPU with a 25-minute timer open. |
| **Scrolling over a timer segment** | **Built, not tried.** It needs a real scroll wheel or trackpad. |
| Release build | Universal (Apple silicon and Intel), hardened runtime, Apple Events entitlement. Reads and controls the real Spotify. |
| Notarized release | **Not run.** Needs an Apple Developer account; see docs/release.md. |
| Open at login, menu bar icon off, right-click menu | **Built, not tried by hand.** |
| `charmnotch://` links | Verified against the running app with `open -g`: open on a module (frontmost app unchanged; links now open without keyboard focus, like a finished timer), timer start with and without minutes, cancel, hide, show, and an unknown link ignored and logged. |
| Raycast extension | Builds and type-checks. Registered with Raycast through `npm run dev`; **Start Timer** launched by Raycast deeplink started a 3-minute timer, including after the dev server stopped. The list command and the Spotify commands were **not tried** in Raycast. |
| Files: dropping | Covered headlessly by `HeadlessDropTests`: a file over the closed island opens it on Files, the drop keeps it, a web link is refused, and the transparent area has no drop target. Also checked once on 2026-12-10 with real pointer events: dragging a file from Finder over the closed island opened it on Files with the drop outline, the drop added the file, and the island closed once the pointer moved away. |
| Files: drags through the transparent window | Verified. A Finder icon dragged around inside the window's transparent area, under the island, moved in Finder and added nothing. |
| Files: clone, not copy | Verified. A 2 GB file copied into the Files folder took no measurable time and no free space. A mounted disk image reports a different volume, so it takes the link path. |
| **Files: dragging out, Copy and paste, Add…, linked items from a real external drive** | **Not tried by hand.** The link path is unit-tested with the volume check stubbed. |
| GIFs pane | Headless tests cover drop routing, rejected files, same-name web drops, Balanced size reduction with unchanged dimensions, duration and loop count, transparency, the silent H.264 sidecar, and Copy of the stored GIF to a private pasteboard. A 50-tile off-screen scroll test checks that newly visible players start and that offscreen players are torn down. The grid, crop and dots were checked in the renders. |
| **GIF preview playback while scrolling, hover zoom, paste into a chat app, and a GIF dragged from a browser** | **Not tried by hand.** The preview file is tested, not live playback in the island. Which browsers hand over GIF data is unknown. |
| Pane pill and dots | Verified by Peter on the real island, 2026-12-10. |
| Off-screen renders of all 33 states | Generated and reviewed by eye. They leave out the recording glow, which `cacheDisplay` can't draw. The model details card isn't among them. |
| Speech model runtime | Verified 2026-12-11 against the real Core ML model: a 5.6 s `say` clip transcribed word for word, and a 37.6 s clip split at a pause into two windows came back complete in 0.93 s. First load 25 s. |
| Voice glow's pixel shader | Verified headlessly through `ImageRenderer`: a gradient comes out as lit 2 pt cells with one-pixel gaps, dense where strong and sparse where faint. |
| Model memory and load time | Measured 2026-12-11: Charm Notch's footprint grows 16–24 MB; first load 26 s (compiling for the Neural Engine), later loads 0.2 s. |
| **Live transcription from the real microphone, the glow moving with a voice, Tab between modules on the real panel** | **Not tried.** Unit tests cover the live loop with a fake microphone and model; the real model's progress reporting is covered by the opt-in test. The in-app download ran to completion once (its progress bar was then fixed). |
| Placement on the real notched display | Verified. Flush with the top, 33 pt tall (the real safe-area inset), centred on the notch at x = 855.5. The notch is half a point off the screen's centre, and Charm Notch follows the notch. |
| Showing the island doesn't activate the app | Verified. The frontmost app was unchanged after launch. |
| Real Spotify adapter: status read | Verified against the running app. Units confirmed: position in seconds, duration in milliseconds. |
| Real Spotify adapter: seek and volume | Verified by writing back current values. Found and fixed the volume off-by-one below. |
| Arguments can't inject script | Verified. A hostile argument is rejected as a non-integer and nothing runs. |
| Hover, click, Escape and click-outside on the real panel | Verified with real pointer and key events in demo mode, recorded and reviewed frame by frame. A peek was fully open within about 200 ms of the pointer arriving (measured before the springs were shortened on 2026-12-10: opening 0.3 → 0.2 s response, closing 0.22 → 0.15 s), follows it to the other tab, and closes on leaving. A click pins; Escape, a click elsewhere, and a second click on the header's middle each close it. The app in front never changed. |
| Clicking through the window's transparent area | Verified. Clicks and hover reach the app underneath. |
| Accessibility tree | Verified by reading it directly: every control has a role and a label, and sliders report "70 percent" and "0:42". The Files rows' Show in Finder, Copy and Remove actions haven't been read live yet. |
| **UI tests** | **Compiled, never run.** macOS's Automation Mode is off on this Mac and turning it on needs the owner's password. Expect some to need adjusting on their first real run. |
| **VoiceOver and Full Keyboard Access, used by a person** | **Not verified.** Only the tree they read from was checked. |
| **Spotify Automation consent prompt and denial** | **Not verified live.** Needs a person to answer the system alert. |
| **Play/pause, next and previous against real Spotify** | **Not run**, to avoid changing what was playing. |
| **Full-screen Spaces, sleep and wake, external display** | **Not verified.** |

### Manual checks still to do

1. After pinning the island and pressing Escape, keep typing in the app you were in. The keystrokes should land there.
2. Turn on Keyboard navigation in System Settings, pin the Files tab, and Tab through it. A focused row should show Show in Finder, Copy and Remove.
3. Drag a file out of Files into Finder and into a chat or mail window. Use Copy and paste into Finder. Add a file from an external drive, check the link arrow, unplug the drive and check it says Not connected.
4. With Spotify playing, open the Spotify tab and answer the Automation prompt. Try play/pause, next, previous, seek and volume.
5. Quit Spotify and confirm Charm Notch shows **Spotify isn't running** and doesn't relaunch it.
6. Put an app in full screen, and sleep and wake the Mac, and check the island is where it should be.

## Decisions that differ from the v1 spec

- **Hover expands.** The spec said hover should only highlight. Changed at Peter's request on 2026-12-08. Hover opens a peek that takes no keyboard focus; a click pins.
- **Size beside a notch comes from the notch.** The spec's 280 × 44 is used for the floating capsule. Beside a notch the island is the notch's width plus 64 pt each side, and the notch's height.
- **Each tab has its own height.** The spec's 420 × 300 became 420 wide with the header plus 304 pt for Files (its panes, footer and pane row), 112 pt for the timer and 150 pt for Spotify. The player needs less room than a list, and the island resizes between them.
- **A floating capsule stays out of full-screen Spaces.** It would cover the full-screen app's own controls. Beside a notch the island sits in the menu-bar band, so it does follow you into full screen.
- **The clipboard history was replaced by Files** on 2026-12-10, at Peter's request: Raycast already keeps a clipboard history.
- **Sold directly, not through the Mac App Store.** Not sandboxed: the sandbox forbids the `osascript` that Spotify control runs. Release builds use the hardened runtime and are notarized, which is what Gatekeeper requires outside the App Store.

## Known limitations

- **Permissions carry over between updates only for builds signed with the sign-key certificate.** macOS ties Microphone, Input Monitoring, Accessibility and Automation to the app's signature requirement. `./frieren.sh sign-key` makes a self-signed certificate (in `secrets/`) and every build `frieren.sh` makes is signed with it (builds stop with an error if it's missing), so the requirement is the bundle ID plus that certificate and stays the same from build to build. Copies installed before the switch were ad-hoc signed and re-grant once. Input Monitoring can show as on but not work after that switch: remove Charm Notch from the list and add it again.

- **Beside a notch the island covers part of the menu bar.** 64 pt each side while collapsed, and 420 pt in all while open. If your menus or status icons reach the notch, the ones nearest it sit under the island.
- **Hovering near the notch opens the island.** The dwell is 50 ms, short enough to feel immediate. A pointer crossing at speed doesn't trigger it, but one moving slowly along the menu bar will. There's no setting to slow it down or turn hover off yet.
- **One island, on the primary display.** There's no display picker.
- **Modules can't be hidden or reordered yet.** All three are always in the dock.
- **A timer doesn't survive quitting Charm Notch.** It lives in memory; the length you last set is remembered.
- **Spotify volume 99 isn't reachable.** Spotify stores one less than it's told for 1–99, so Charm Notch asks for one more. That makes every other value exact and turns 99 into 100.
- **Spotify Connect.** When playback is on another device, the desktop app may report incomplete metadata. Charm Notch shows what it's given and never fills in gaps.
- **Simulated display profiles test the layout maths only.** They aren't proof of behaviour on hardware that wasn't tested: an external monitor, or a notchless Mac.
- **Files dragged from some apps don't land.** Only drags that carry a file, or GIF data, are taken. Anything an app only promises to write later, such as some browsers' image drags, is ignored.
- **Modules can't open on a pane from a link.** `charmnotch://open/files` opens on the last pane used.
- **The list doesn't watch its folder.** It refreshes whenever the island opens on Files, not when something changes the folder behind its back.
- **Earlier builds' clipboard history is still on disk** at `~/Library/Application Support/Island/Clipboard.store` (and its `-shm` and `-wal` files). Nothing reads it any more; delete it when you like.
