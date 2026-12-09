import Foundation

/// Fixed content for `--demo-data`, so UI tests and screenshots always see the same history.
enum DemoData {
    struct Entry {
        let text: String
        /// How long before launch it was "copied".
        let age: TimeInterval
        var isPinned = false
    }

    /// Newest first. Two pinned entries, six recent, a mix of text and links.
    static let clipboard: [Entry] = [
        Entry(text: "git rebase --interactive origin/main", age: 2 * 60),
        Entry(text: "https://macnotch.io/", age: 9 * 60),
        Entry(text: "Meeting moved to 3:30, room 4B", age: 47 * 60),
        Entry(text: "SELECT id, email FROM users WHERE created_at > now() - interval '7 days';", age: 3 * 3600),
        Entry(text: "The quick brown fox jumps over the lazy dog", age: 26 * 3600),
        Entry(text: "hello@example.com", age: 3 * 86_400),
        Entry(text: "https://developer.apple.com/documentation/appkit/nspanel", age: 5 * 86_400, isPinned: true),
        Entry(text: "Release checklist: bump version, tag, post in #releases", age: 9 * 86_400, isPinned: true),
    ]

    /// Loads the demo history into an empty repository.
    static func seedClipboard(into repository: ClipboardRepository, now: Date) async throws {
        // Oldest first, so each insert is the newest entry so far and none is merged as an adjacent duplicate.
        for entry in clipboard.reversed() {
            guard let clip = CapturedClip(entry.text) else { continue }
            let item = try await repository.record(clip, at: now.addingTimeInterval(-entry.age))
            if entry.isPinned {
                try await repository.setPinned(true, id: item.id)
            }
        }
    }
}
