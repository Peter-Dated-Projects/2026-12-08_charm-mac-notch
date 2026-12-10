# Privacy policy (draft)

> Draft written from what the code does. Have it reviewed before you publish it, and add the company's name and a
> contact address.

Island runs entirely on your Mac. It has no account, no analytics, no crash reporting and no servers of its own.

## Clipboard history

- Off until you turn it on.
- Keeps plain text and web links you copy, in `~/Library/Application Support/Island/` on your Mac. Nothing is
  uploaded or synced.
- Skips anything another app marks as private or temporary, as password managers do for passwords and one-time
  codes.
- Keeps the newest 100 unpinned entries for 30 days. Pinned entries stay until you remove them. **Clear** deletes
  everything.
- Does not record which app something was copied from.
- Follows macOS's Paste from Other Apps setting, and never reads the clipboard when it is set to Always Deny.

## Spotify

- Island talks to the Spotify app on your Mac through macOS Automation, only with your permission, and only
  while Spotify is running.
- It reads what is playing and sends the playback commands you choose. It never signs in to Spotify, and never
  reads your library or account.
- Album artwork is loaded from the address Spotify gives it, which is Spotify's own image server. That is the
  only network request Island makes.

## Contact

<!-- company name and support email -->
