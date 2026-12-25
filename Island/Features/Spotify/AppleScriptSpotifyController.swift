import AppKit

/// Talks to the installed Spotify desktop app through its AppleScript dictionary, by running `/usr/bin/osascript`.
///
/// Verified against Spotify 1.3.9 on macOS 26.6. Three things differ from what the scripting dictionary suggests:
/// - `duration` is in **milliseconds** (the dictionary says seconds), while `player position` really is in seconds.
/// - Setting `sound volume` to 1–99 stores one less than asked (50 becomes 49). 0 and 100 are exact.
/// - A seek takes effect just after the command returns, so the reply to the seek still shows the old position.
actor AppleScriptSpotifyController: SpotifyControlling {
    static let bundleIdentifier = "com.spotify.client"

    /// The first Apple Event may be held by the Automation consent prompt, which waits on the user.
    private static let consentTimeout: TimeInterval = 120
    private static let normalTimeout: TimeInterval = 5
    private var hasHeardFromSpotify = false

    /// One fixed script for every request. The command and its number arrive as `argv`, so nothing that Spotify
    /// or the user controls is ever spliced into script source or passed through a shell.
    /// The `is running` test is what keeps a status read from launching Spotify.
    private static let script = """
    on textOrEmpty(v)
    	try
    		return v as text
    	on error
    		return ""
    	end try
    end textOrEmpty

    on run argv
    	set command to item 1 of argv
    	if application id "com.spotify.client" is not running then return "not-running"
    	tell application id "com.spotify.client"
    		if command is "playpause" then
    			playpause
    		else if command is "next" then
    			next track
    		else if command is "previous" then
    			previous track
    		else if command is "seek" then
    			set player position to ((item 2 of argv) as integer)
    		else if command is "volume" then
    			set sound volume to ((item 2 of argv) as integer)
    		else if command is "play" then
    			if (count of argv) > 2 then
    				play track (item 2 of argv) in context (item 3 of argv)
    			else
    				play track (item 2 of argv)
    			end if
    		else if command is "playlist" then
    			set shuffling to ((item 3 of argv) is "1")
    			play track (item 2 of argv)
    		end if
    		set sep to character id 31
    		set trackText to ""
    		try
    			set t to current track
    			set trackText to my textOrEmpty(id of t) & sep & my textOrEmpty(name of t) & sep & my textOrEmpty(artist of t) & sep & my textOrEmpty(album of t) & sep & my textOrEmpty(duration of t) & sep & my textOrEmpty(artwork url of t)
    		end try
    		return (player state as text) & sep & my textOrEmpty(sound volume) & sep & my textOrEmpty(player position) & sep & trackText
    	end tell
    end run
    """

    func playback() async throws -> SpotifyPlayback {
        try await request(["status"])
    }

    @discardableResult
    func send(_ command: SpotifyCommand) async throws -> SpotifyPlayback {
        try await request(Self.arguments(for: command))
    }

    func launch() async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) else {
            throw SpotifyError.notInstalled
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } catch {
            throw SpotifyError.failed(error.localizedDescription)
        }
    }

    // MARK: Request

    private func request(_ arguments: [String]) async throws -> SpotifyPlayback {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) != nil else {
            throw SpotifyError.notInstalled
        }
        // Checked by bundle identifier, which cannot launch anything. No process is spawned while Spotify is closed.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).isEmpty else {
            throw SpotifyError.notRunning
        }

        let timeout = hasHeardFromSpotify ? Self.normalTimeout : Self.consentTimeout
        let output = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            // osascript blocks until Spotify answers, so it runs on a background queue, never the main thread.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try Self.runScript(arguments: arguments, timeout: timeout) })
            }
        }
        let playback = try Self.parse(output)
        hasHeardFromSpotify = true
        return playback
    }

    private static func runScript(arguments: [String], timeout: TimeInterval) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // "-" reads the script from stdin; the rest become argv for `on run`.
        process.arguments = ["-"] + arguments
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        do {
            try process.run()
        } catch {
            throw SpotifyError.failed("Couldn't start osascript: \(error.localizedDescription)")
        }
        input.fileHandleForWriting.write(Data(script.utf8))
        try? input.fileHandleForWriting.close()

        let watchdog = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        if process.terminationReason == .uncaughtSignal { throw SpotifyError.timeout }
        guard process.terminationStatus == 0 else {
            throw error(fromStandardError: String(decoding: errorData, as: UTF8.self))
        }
        return String(decoding: outputData, as: UTF8.self)
    }

    // MARK: Pure translation, unit-tested without running anything

    static func arguments(for command: SpotifyCommand) -> [String] {
        switch command {
        case .playPause: ["playpause"]
        case .next: ["next"]
        case .previous: ["previous"]
        // Whole numbers only: AppleScript parses decimals using the user's locale, so "12.5" fails where "," is the separator.
        case .seek(let seconds): ["seek", String(Int(max(0, seconds).rounded()))]
        case .setVolume(let volume): ["volume", String(volumeToSend(for: volume))]
        // A URI that isn't Spotify's becomes a plain status read: nothing else reaches the script.
        case .play(let uri, let context):
            !SpotifyCommand.isSpotifyURI(uri) ? ["status"]
                : context.map { SpotifyCommand.isSpotifyURI($0) ? ["play", uri, $0] : ["play", uri] } ?? ["play", uri]
        case .playList(let uri, let shuffled):
            SpotifyCommand.isSpotifyURI(uri) ? ["playlist", uri, shuffled ? "1" : "0"] : ["status"]
        }
    }

    /// Spotify stores one less than it is told for 1–99, so ask for one more. Without this a single-step
    /// increase (49 to 50) would be sent as 50, stored as 49, and never take effect.
    static func volumeToSend(for wanted: Int) -> Int {
        let clamped = min(100, max(0, wanted))
        return clamped == 0 ? 0 : min(100, clamped + 1)
    }

    static func parse(_ output: String) throws -> SpotifyPlayback {
        let text = output.trimmingCharacters(in: .newlines)
        if text == "not-running" { throw SpotifyError.notRunning }

        let fields = text.components(separatedBy: "\u{1F}")
        guard fields.count >= 3, let state = playerState(fields[0]) else {
            throw SpotifyError.failed("Spotify sent a reply Charm Notch didn't understand.")
        }

        var track: SpotifyTrack?
        if fields.count >= 9, !(fields[3].isEmpty && fields[4].isEmpty) {
            let milliseconds = number(fields[7]) ?? 0
            track = SpotifyTrack(
                id: fields[3],
                title: fields[4],
                artist: fields[5].isEmpty ? nil : fields[5],
                album: fields[6].isEmpty ? nil : fields[6],
                duration: milliseconds > 0 ? milliseconds / 1000 : nil,
                artworkURL: URL(string: fields[8]).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil }
            )
        }
        return SpotifyPlayback(
            state: state,
            track: track,
            position: max(0, number(fields[2]) ?? 0),
            volume: min(100, max(0, Int(number(fields[1]) ?? 0)))
        )
    }

    static func error(fromStandardError message: String) -> SpotifyError {
        // AppleScript error numbers: -1743 not authorised, -600/-609 app gone, -1712 Apple Event timed out.
        if message.contains("-1743") { return .permissionDenied }
        if message.contains("(-600)") || message.contains("(-609)") { return .notRunning }
        if message.contains("-1712") { return .timeout }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failed(trimmed.isEmpty ? "Spotify didn't respond." : trimmed)
    }

    private static func playerState(_ text: String) -> SpotifyPlayerState? {
        switch text {
        // The raw four-character codes are what AppleScript prints if Spotify's terminology isn't in scope.
        case "playing", "«constant ****kPSP»": .playing
        case "paused", "«constant ****kPSp»": .paused
        case "stopped", "«constant ****kPSS»": .stopped
        default: nil
        }
    }

    /// AppleScript writes reals with the user's decimal separator, so "66,6" and "66.6" are both accepted.
    private static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }
}
