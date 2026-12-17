# Privacy policy (draft)

> Draft written from what the code does. Have it reviewed before you publish it, and add the company's name and a
> contact address.

Charm Notch runs entirely on your Mac. It has no account, no analytics, no crash reporting and no servers of its own.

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
- It reads what is playing and sends the playback commands you choose. It never signs in to Spotify, and never
  reads your library or account.
- Album artwork is loaded from the address Spotify gives it, which is Spotify's own image server. That and the
  speech model download are the only network requests Charm Notch makes, besides update checks.

## Updates

- Released copies ask GitHub (api.github.com) for the newest release of Charm Notch shortly after launch and every
  six hours. The request carries no account and nothing about you beyond what any web request does: your IP
  address and the app's network headers.
- When there is a newer release, its disk image is downloaded from GitHub into `~/Library/Caches/app.charm.Island/`,
  checked against a signature, and installed only when you choose Install and Relaunch.

## Contact

<!-- company name and support email -->
