# Verification, decisions and limitations

Moved out of the README. Read the table before trusting any behaviour that isn't unit-tested.

## What was verified, and what wasn't

Last verified 2026-12-09 on a 15-inch MacBook Air (notched, 1710 × 1107 points), macOS 26.6, Xcode 26.6, Spotify 1.3.9. The rows dated 2026-12-18 (apps, themes, hands-free, Weather, Calendar, Chat) were checked by unit tests and off-screen renders only; none of them has been used on the running app yet.

| Check | Result |
| --- | --- |
| Clean build | Passes, no warnings from project code. |
| Unit tests | 379 pass, 2026-12-20 (one opt-in test, against the downloaded speech model, skips unless `TEST_RUNNER_COHERE_MODEL_DIR` is set; it passed on 2026-12-11). |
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
| GIFs from videos | Headless tests (`VideoGIFTests`) make H.264 clips and check: nothing is kept before Add GIF; each quality stays under its size and a bigger one is never smaller; frame count and play length; a lower frame rate gives a larger picture at the same size; a long video uses its first 10 s; Cancel leaves nothing; a broken video says so; Files keeps a video as a file. On three 9–11 s 720p–1080p clips (2026-12-20) every result was under its size (closest 244 KB of 250); reading frames took 0.2–5.5 s, making a GIF 0.2–0.5 s; busy clips land at 200 px and use the first 1–10 s. Two renders (`gifs-video`, `gifs-video-shortened`). **Not tried on the running app:** a real drop from Finder, the preview playing, phone videos (HEVC, rotated, HDR). |
| **GIF preview playback while scrolling, hover zoom, paste into a chat app, and a GIF dragged from a browser** | **Not tried by hand.** The preview file is tested, not live playback in the island. Which browsers hand over GIF data is unknown. |
| Pane pill and dots | Verified by Peter on the real island, 2026-12-10. |
| Off-screen renders of all 85 states | Generated and reviewed by eye. They leave out the recording glow, which `cacheDisplay` can't draw. The model details card isn't among them. |
| Apps, themes, settings window | Unit-tested and rendered 2026-12-18: the six-app cap, order and switches saved; every one of the 26 theme versions keeps text at 4.5:1 or better on everything it puts behind it; Midnight, dark, renders the island exactly as it was before themes. **Not tried on the running app:** dragging rows in Settings → Apps, and each theme's motion, which a still render can't show. |
| Hands-free recording | Unit-tested with a fake shortcut and microphone: a double tap latches, a lone tap keeps nothing, the next clean press ends it, a chord with another key doesn't, and the 15-minute limit still applies. **The tap timing (300 ms a tap, 400 ms between) has not been tried by hand.** |
| Weather | Unit-tested against recorded-shape responses: the request, caching by `Expires`, `If-Modified-Since`, back-off, that nothing is sent without a contact, that the contact the user types is kept, used and removable, and that one with a line break or space is refused. Renders of the Settings form before and after (`settings-weather-contact`, `settings-weather`). **No request has ever been made to api.met.no**, and the city search has not been run against Apple's geocoder. |
| Weather's colour and motion (2.1.x) | Unit-tested 2026-12-20: `wind_speed` read from the reply, windy only above 20 km/h and said in km/h or mph, a scene for every sky, the temperature scale's stops and clamping, and its colours reaching 4.5:1 on every colour of every theme. Each sky's held frame rendered (`weather-skies`) and reviewed by eye, with Today, Week, windy and a light theme. |
| Weather's motion and Spotify's bars: CPU | Profiled 2026-12-20 on a Release build launched with fakes (`--ui-testing --demo-weather=ready`, `--demo-data`), opened by a `charmnotch://` Apple Event sent to its own process, `top` once a second and `sample`. Weather open: about 7% of a core with a `TimelineView`, 0.5–2% through `FrameCanvas`. Spotify's bars, island closed: 8.7% before, 3.6% as resized layers, most of what's left being the demo's fake audio, which a real tap doesn't synthesise. Hidden: 0%. The window server's share was too noisy to read. The theme backdrop, the timer's outline and Voice's loading bar moved to the same `FrameCanvas` (the outline checked drawing about 20 frames a second on a running one-minute timer); not measured before and after. |
| **Weather's motion and Spotify's bars by eye: smoothness, Reduce Motion, Apple's multicolour symbols** | **Not checked by eye.** Bitmap renders show one held frame; the moving frame is checked as pixels in `WeatherTests`. Run `./frieren.sh run --demo-data` and watch. |
| Calendar | Unit-tested with `FakeCalendar`. **Not run against real calendars:** the access prompt, a refusal, and Google or Exchange accounts need a person. |
| Chat | Unit-tested: the request, the stream's parsing, errors, Stop, and that the key is written nowhere but the secret store. **Never run against Anthropic's API or the real Keychain.** |
| Speech model runtime | Verified 2026-12-11 against the real Core ML model: a 5.6 s `say` clip transcribed word for word, and a 37.6 s clip split at a pause into two windows came back complete in 0.93 s. First load 25 s. |
| Voice glow's pixel shader | Verified headlessly through `ImageRenderer`: a gradient comes out as lit 2 pt cells with one-pixel gaps, dense where strong and sparse where faint. |
| Model memory and load time | Measured 2026-12-11: Charm Notch's footprint grows 16–24 MB; first load 26 s (compiling for the Neural Engine), later loads 0.2 s. |
| **Opening the microphone through Core Audio (replaced `AVAudioEngine`), and reopening it when it goes quiet or is unplugged** | **Not tried on a real microphone.** Unit tests cover mixing its channels down and a press made while the last note is being written. `TEST_RUNNER_REAL_MICROPHONE=1 ./frieren.sh test unit` opens the real one. |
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
| Spotify's bars: analysis, smoothing and the switch | Unit-tested 2026-12-17 with synthetic tones and `FakeSpotifyAudioTap`: a tone lands in the bar for its pitch, bars are scaled to the loudest and fall slower than they rise, and nothing listens unless the switch is on and Spotify is playing. Rendered at header size, listening and at rest, and reviewed by eye. |
| Core Audio calls behind the tap | Checked 2026-12-17 on macOS 26.6 with a scratch script that started no IO: Spotify appears to Core Audio as `com.spotify.client`, the private tap and private aggregate device were created with the app's settings and destroyed again, and the tap reported 48 kHz mono Float32. |
| **The real tap on Spotify: bars moving with music, the System Audio Recording prompt, refusing it, macOS's recording indicator, sleep and wake, changing output device** | **Not tried.** The first start shows a system prompt, so it needs a person. `./frieren.sh logs` prints `listening to Spotify`, or the step that failed. |
| Spotify's Playlist and Queue pages (2.1) | Unit-tested 2026-12-18 against `FakeSpotifyWebAPI` and recorded-shape JSON: PKCE (RFC 7636's example), a redirect from another sign-in refused, the refresh token kept only in the secret store and replaced when Spotify hands out a new one, a revoked sign-in forgotten, one retry after a 401, `QUOTA_EXCEEDED` told apart from a rate limit, `item` and the old `track` field both decoded, reads only when a page is shown or the song changes and never while hidden, 50 songs a page, Spotify's own playlists explained instead of listed, every page within Files' height. Rendered in every state and reviewed by eye. |
| **Spotify's Web API for real: the sign-in sheet, the first requests, playing a song in its playlist (and in Liked Songs), adding to the queue, a Free account, the quota** | **Not tried.** Needs a Client ID from your own developer app and a person at the keyboard. Playing inside Liked Songs uses the context `spotify:user:<id>:collection`, which isn't documented for AppleScript. |
| **Full-screen Spaces, sleep and wake, external display** | **Not verified.** |

### Manual checks still to do

1. After pinning the island and pressing Escape, keep typing in the app you were in. The keystrokes should land there.
2. Turn on Keyboard navigation in System Settings, pin the Files tab, and Tab through it. A focused row should show Show in Finder, Copy and Remove.
3. Drag a file out of Files into Finder and into a chat or mail window. Use Copy and paste into Finder. Add a file from an external drive, check the link arrow, unplug the drive and check it says Not connected.
4. With Spotify playing, open the Spotify tab and answer the Automation prompt. Try play/pause, next, previous, seek and volume.
5. Quit Spotify and confirm Charm Notch shows **Spotify isn't running** and doesn't relaunch it.
6. Put an app in full screen, and sleep and wake the Mac, and check the island is where it should be.
7. Create a Spotify developer app, add `charmnotch-spotify://callback`, paste its Client ID in Settings → Spotify and Connect. Swipe to Playlist and Queue, play a song from each, add one to the queue, and check what plays next. Try Liked Songs and Discover Weekly from the picker.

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
- **Six apps at most.** The dock has three places a side. With seven apps, one is always off.
- **Chat is plain text, one conversation, not saved.** No Markdown, no attachments, no history.
- **Weather is by city, not by where you are.** Charm Notch never asks for Location.
- **Calendar only reads.** It can't add or answer an event, and gives no heads-up before one starts.
- **A timer doesn't survive quitting Charm Notch.** It lives in memory; the length you last set is remembered.
- **Spotify volume 99 isn't reachable.** Spotify stores one less than it's told for 1–99, so Charm Notch asks for one more. That makes every other value exact and turns 99 into 100.
- **The bars can't tell a refused permission from silence.** macOS has no public call for System Audio Recording's state, so with it refused the bars sit flat and say nothing. They also sit flat while Spotify Connect plays on another device, since this Mac then outputs no sound.
- **Spotify's Playlist and Queue pages need your own Spotify developer app.** Spotify's Personal tier allows the app's owner and five other people, requires Premium for the owner, and is for non-commercial use. A paid release would need a Business-tier app, which needs a registered company.
- **Spotify's queue is a preview.** Spotify returns at most about 20 songs ahead, can't page further, doesn't say which ones you queued yourself, and can't skip straight to one: clicking a queued song plays it, and the queue restarts from there. History is the last 50 songs and leaves out podcasts.
- **Spotify's own playlists can't be listed.** Discover Weekly, Daily Mix and editorial playlists say so instead; they can still be played.
- **Adding to the queue needs Premium.** Playing a song from a list doesn't: that goes through the Spotify app.
- **Spotify Connect.** When playback is on another device, the desktop app may report incomplete metadata. Charm Notch shows what it's given and never fills in gaps.
- **Simulated display profiles test the layout maths only.** They aren't proof of behaviour on hardware that wasn't tested: an external monitor, or a notchless Mac.
- **Files dragged from some apps don't land.** Only drags that carry a file, or GIF data, are taken. Anything an app only promises to write later, such as some browsers' image drags, is ignored.
- **Modules can't open on a pane from a link.** `charmnotch://open/files` opens on the last pane used.
- **The list doesn't watch its folder.** It refreshes whenever the island opens on Files, not when something changes the folder behind its back.
- **Earlier builds' clipboard history is still on disk** at `~/Library/Application Support/Island/Clipboard.store` (and its `-shm` and `-wal` files). Nothing reads it any more; delete it when you like.
