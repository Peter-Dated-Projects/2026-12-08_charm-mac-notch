# Charm Notch

A Dynamic Island-style control surface for macOS. On a Mac with a notch it fuses with the notch; on any other display
it floats as a capsule under the menu bar. It holds up to six apps of your choosing, and below its black header it
takes a theme, in light or dark.

| Collapsed, beside a notch | Files |
| --- | --- |
| ![Collapsed beside a notch](docs/screenshots/collapsed-notched.png) | ![Files pane](docs/screenshots/files-notchless.png) |

| Voice notes | Weather |
| --- | --- |
| ![Voice notes](docs/screenshots/voice-notes.png) | ![Weather](docs/screenshots/weather-today.png) |

| Themes, dark | Settings |
| --- | --- |
| ![The themes, dark](docs/screenshots/themes-dark.png) | ![Settings, Apps](docs/screenshots/settings-apps.png) |

More in [docs/screenshots/](docs/screenshots/); `./frieren.sh screenshots` renders all 81 states.

## Theme lab

    ./frieren.sh themes

Opens `http://127.0.0.1:8765` in your browser: change a theme's colours and background picture and see the island
redrawn by the app's own views. Changes are kept as drafts until you press **Promote**. To add a theme to the next
version or take one out, tick it under **Themes in the next version**, which writes
[Island/Themes/shipped-themes.json](Island/Themes/shipped-themes.json). Code and saved themes are in
[Tools/ThemeLab/](Tools/ThemeLab/).

## Apps

Choose and order them in **Settings → Apps**. Up to six are on at once; one that is off runs nothing.

- **Files** keeps files and folders you drop on the island, and a **GIFs** pane keeps GIFs in a grid. Drop a video there to make a GIF: a preview, a size to stay under (Low, Medium, High: 250 KB, 500 KB, 1 MB) and a frame rate (a lower one leaves room for a larger picture). Copies on the same disk are APFS clones (instant, no extra space); items on another disk are linked. Removing one never touches the original.
- **Timer** with presets, typed hours and minutes, and a live activity in the closed island while it runs.
- **Voice** records voice notes and transcribes them on your Mac with Cohere Transcribe 2.0 Nano (a one-time 530 MB download). Hold the push-to-talk shortcut to record from any app, or **double-tap it to keep recording hands-free** until you press it again. Finished notes can be copied or pasted automatically.
- **Spotify** controls the desktop app. Connect your Spotify account (Settings → Spotify, about five minutes with a free developer app of your own) and you can swipe from the player to **the playlist that's playing** and to **your history and queue**, play any song in them, and add any song to the queue. The header's bars can follow the music (off by default).
- **Weather** for a city you pick, from MET Norway, with temperatures in colour and the sky (sun, rain, snow, wind and more) moving softly behind it. Off until you give MET Norway a contact in Settings (see Permissions).
- **Calendar** lists the next one to three days from the calendars macOS already has, including Google through Internet Accounts.
- **Chat** with Claude, using your own Anthropic API key, kept in the Keychain. Conversations aren't saved.

Hover opens a peek without taking keyboard focus; a click pins it until Escape or a click elsewhere. Tab and Shift-Tab
move between apps. Settings is an ordinary window, opened from the menu bar icon or the island's right-click menu.

## Install

Download `Charm-Notch.dmg` from the [latest release](../../releases/latest) and drag the app to Applications. It
updates itself from GitHub releases; nothing installs until you choose **Install and Relaunch**. Requires macOS 15.4
or newer.

## Build and run

```bash
./frieren.sh setup                # once: checks Xcode and the Metal toolchain, creates .env.deploy
./frieren.sh run                  # build and launch
./frieren.sh run --demo-data      # fake data everywhere: no real files, Spotify, calendars, Keychain or network
./frieren.sh stop | status | logs
./frieren.sh package              # universal Release DMG in dist/
./frieren.sh publish "notes"      # build, sign and publish a GitHub release (docs/release.md)
./frieren.sh help
```

Launch with `./frieren.sh run` or from Finder, not the binary, so macOS attributes permission prompts to Charm Notch.
Every build is signed with the certificate in `secrets/`, so permissions survive updates. Other launch arguments
(`--simulate-display=`, `--demo-timer=`, `--demo-weather=` and more) are in `Island/App/LaunchConfiguration.swift`.

Needs Xcode 16.3 or newer. One dependency: VoiceGlowKit from [Libraries.dev](https://github.com/Jakubantalik/Libraries.dev)
(MIT). Licence notices are in `Island/Acknowledgements.txt`, which ships in the app.

## Permissions

Each is asked for only when you use the feature that needs it:

| Permission | Asked for when |
| --- | --- |
| Automation (Spotify) | It first controls Spotify. It never launches Spotify itself. |
| Microphone | You first record. |
| Calendars | You press **Allow…** in Settings → Calendar. Read only. |
| Input Monitoring | You choose a shortcut macOS can't register itself (Fn, modifiers only, several keys). |
| Accessibility | You turn on auto-paste in Settings → Voice. Used only to press ⌘V. |
| System Audio Recording | You turn on the moving bars in Settings → Spotify. Only Spotify's sound, held in memory. |

It never asks for Screen Recording. Over the network it sends: Weather, the city's position rounded to about a
kilometre, to `api.met.no`; Chat, your conversation and key to `api.anthropic.com`; Spotify, once you connect it, requests for your playlist,
queue and history to `api.spotify.com` and the sign-in to `accounts.spotify.com`; plus album art, the one-time
speech model download and update checks. See [docs/privacy.md](docs/privacy.md).

**Weather needs your contact.** MET Norway's [terms](https://api.met.no/doc/TermsOfService) require a contact address in
each request. Until you enter your email or website in Settings → Weather and accept the terms, Weather sends nothing and stays off.

## Links and Raycast

`charmnotch://` links drive it from Raycast, Shortcuts or `open -g`. None of them add or remove files or launch Spotify.

| URL | Does |
| --- | --- |
| `charmnotch://open`, `open/<app>` | Opens the island, on an app if named (`files`, `timer`, `voice`, `spotify`, `weather`, `calendar`, `chat`) |
| `charmnotch://timer/start?minutes=25` | Starts the timer (1 to 1439 minutes) |
| `charmnotch://timer/pause`, `resume`, `cancel` | The timer's buttons |
| `charmnotch://spotify/playpause`, `next`, `previous` | Spotify, only if it's already running |
| `charmnotch://show`, `hide`, `settings` | The menu bar items |

`raycast/` is a Raycast extension built on these: `cd raycast && npm install && npm run dev`.

## Testing

```bash
./frieren.sh test          # unit tests: headless, about 100 seconds, nothing appears on screen
./frieren.sh test ui       # drives the real pointer and keyboard
./frieren.sh screenshots   # renders every state to artifacts/screenshots/
```

No automated test touches your Files folder, Spotify, calendars, Keychain or the network. UI tests need macOS UI
automation turned on once: `sudo automationmodetool enable-automationmode-without-authentication`.

What has and hasn't been checked on real hardware, the manual checks still to do, and known limitations are in
[docs/verification.md](docs/verification.md). Code layout and project rules are in [AGENTS.md](AGENTS.md).
