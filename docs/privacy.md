# Privacy policy (draft)

> Draft written from what the code does. Have it reviewed before you publish it, and add the company's name and a
> contact address.

Charm Notch runs on your Mac. It has no account, no analytics, no crash reporting and no servers of its own. Two of its apps reach other services, and only for what they are for: Weather fetches a forecast, and Chat sends what you type to Anthropic.

## Files

- Keeps dropped files and GIFs in `~/Library/Application Support/Island/Files/` and `…/GIFs/` on your Mac. The Files pane links to items from another disk. The GIFs pane keeps a local GIF copy, compressing it when worthwhile, and may cache a small video for display only. Nothing is uploaded or synced.
- Keeps them until you remove them. Remove and **Clear** delete Charm Notch's copies, previews and links, never your originals.
- Never reads the clipboard. **Copy**, or clicking a GIF, writes the file you chose to it, and only then.

## Voice notes

- Charm Notch uses the microphone only while you're recording a voice note, and only with your permission. The
  island stays open and glows for as long as it listens.
- The optional push-to-talk shortcut turns the microphone on only while you hold it, and off as soon as you let go. For ordinary shortcuts, macOS tells Charm Notch when the configured shortcut is used. Other shortcuts (the default left Command + left Option, Fn/Globe, modifiers only, or several regular keys) need optional Input Monitoring permission. While such a binding is enabled, Charm Notch checks key codes and modifier flags in memory to recognize the configured chord. It doesn't read typed text, log or store keystrokes, or change or block events.
- Auto-paste is off unless you turn it on in Settings → Voice. It needs Accessibility permission, which Charm Notch uses only to press ⌘V once in the app in front when a transcript finishes. The transcript goes through the clipboard, as with auto-copy. Charm Notch doesn't read other apps' windows or text with this permission.
- What you say is transcribed on your Mac. The audio never leaves it and is discarded once transcribed. Only the
  text is kept, in `~/Library/Application Support/Island/VoiceNotes/`, until you remove it.
- Finished notes replace the clipboard contents when **Auto-copy** is on (the default). Turn it off in Voice to copy only when you click a note. Charm Notch doesn't read the clipboard or copy partial transcripts.
- The speech model is downloaded from Hugging Face (huggingface.co) once, when you ask for it. That request sends
  nothing about you or your notes.

## Spotify

- Charm Notch talks to the Spotify app on your Mac through macOS Automation, only with your permission, and only
  while Spotify is running.
- It reads what is playing and sends the playback commands you choose, including playing a song you pick from a list.
- Only if you connect your Spotify account in Settings → Spotify, through a Spotify developer app you create
  yourself, does Charm Notch use Spotify's Web API. It signs in on Spotify's own page (`accounts.spotify.com`),
  which Charm Notch never sees your password on, and keeps the sign-in in your Keychain. It then asks
  `api.spotify.com` for the list that's playing, your queue, your last 50 songs and your playlists (Liked Songs
  included), and adds songs to your queue when you ask. It asks only while one of those pages is on show, or when
  the song changes while it is. It never edits a playlist or your library, and keeps nothing on disk but the
  sign-in. Disconnect in Settings → Spotify removes the sign-in from the Keychain.
- The bars beside the notch can follow Spotify's sound. This is off unless you turn it on in Settings → Spotify, and
  it needs macOS's System Audio Recording permission. While it's on and Spotify is playing, Charm Notch listens to
  Spotify's output, and no other app's, to work out how tall each bar is. It holds about a tenth of a second of
  sound in memory at a time, and never records, saves or sends it.
- Album artwork is loaded from the address Spotify gives it, which is Spotify's own image server.

## Weather

- Charm Notch never asks for your location. You choose a city in Settings → Weather. Searching for one sends what
  you type to Apple's geocoding service.
- While Weather is switched on, about once an hour Charm Notch asks MET Norway (api.met.no) for the forecast at
  that city's position, rounded to two decimal places (about a kilometre). The request carries the app's name and
  version and the email or web address you gave in Settings → Weather when accepting MET Norway's terms, as those
  terms require. Nothing is sent until you give one, and Remove stops it.
- The last forecast, the chosen city and your contact are kept on your Mac, in
  `~/Library/Application Support/Island/Weather/` and the app's preferences.

## Calendar

- Charm Notch reads your calendars only if you allow it, from Settings → Calendar. It reads events for today and
  up to two days after, to list them.
- It never adds, changes or removes an event, and nothing it reads leaves your Mac or is saved by Charm Notch.
- Which calendars you have hidden is kept in the app's preferences.

## Chat

- Chat works only with your own Anthropic API key, which is kept in your Mac's Keychain.
- When you send a message, the conversation so far and your key go to Anthropic (api.anthropic.com), and the
  answer comes back. Anthropic handles it under its own terms and privacy policy, and bills your account.
- Charm Notch keeps the conversation in memory only. It is gone when you start a new chat or quit.

## Themes

- Themes use nothing outside the app. The one you picked is kept in the app's preferences.

## Updates

- Released copies ask GitHub (api.github.com) for the newest release of Charm Notch shortly after launch and every
  six hours. The request carries no account and nothing about you beyond what any web request does: your IP
  address and the app's network headers.
- When there is a newer release, its disk image is downloaded from GitHub into `~/Library/Caches/app.charm.Island/`,
  checked against a signature, and installed only when you choose Install and Relaunch.

## Contact

<!-- company name and support email -->
