import Foundation
import SwiftData

enum ClipboardRetention {
    /// Unpinned entries kept. Pinned entries do not count toward this.
    static let maxUnpinned = 100
    /// Unpinned entries older than this are pruned.
    static let maxAge: TimeInterval = 30 * 24 * 60 * 60
}

/// Persists, searches, pins, deletes and prunes clipboard history.
protocol ClipboardRepository: Sendable {
    /// Entries newest first. An empty query returns everything; otherwise a case-insensitive substring match.
    func items(matching query: String) async throws -> [ClipboardItem]
    func count() async throws -> Int
    /// Stores a capture. A copy identical to the newest entry moves that entry to the top instead of duplicating it.
    @discardableResult func record(_ clip: CapturedClip, at date: Date) async throws -> ClipboardItem
    func setPinned(_ isPinned: Bool, id: UUID) async throws
    func delete(id: UUID) async throws
    /// Deletes every entry, pinned ones included.
    func clearAll() async throws
    /// Applies the count and age limits to unpinned entries.
    func prune(now: Date) async throws
}

/// SwiftData-backed history. A model actor, so all disk work happens off the main thread.
@ModelActor
actor SwiftDataClipboardRepository: ClipboardRepository {
    private var newestFirst: FetchDescriptor<ClipboardEntry> {
        FetchDescriptor(sortBy: [SortDescriptor(\.capturedAt, order: .reverse)])
    }

    func items(matching query: String) throws -> [ClipboardItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // History is capped at a few hundred rows, so filtering in memory is cheaper than it is worth optimising.
        return try modelContext.fetch(newestFirst)
            .filter { needle.isEmpty || $0.text.localizedCaseInsensitiveContains(needle) }
            .map(\.item)
    }

    func count() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<ClipboardEntry>())
    }

    @discardableResult
    func record(_ clip: CapturedClip, at date: Date) throws -> ClipboardItem {
        var newest = newestFirst
        newest.fetchLimit = 1

        let entry: ClipboardEntry
        if let top = try modelContext.fetch(newest).first, top.text == clip.text {
            top.capturedAt = date
            entry = top
        } else {
            entry = ClipboardEntry(text: clip.text, contentType: clip.contentType, capturedAt: date)
            modelContext.insert(entry)
        }
        try applyLimits(now: date)
        try modelContext.save()
        return entry.item
    }

    func setPinned(_ isPinned: Bool, id: UUID) throws {
        guard let entry = try entry(id: id) else { return }
        entry.isPinned = isPinned
        // Unpinning can push the unpinned set over its cap.
        try applyLimits(now: .now)
        try modelContext.save()
    }

    func delete(id: UUID) throws {
        guard let entry = try entry(id: id) else { return }
        modelContext.delete(entry)
        try modelContext.save()
    }

    func clearAll() throws {
        try modelContext.delete(model: ClipboardEntry.self)
        try modelContext.save()
    }

    func prune(now: Date) throws {
        try applyLimits(now: now)
        try modelContext.save()
    }

    private func entry(id: UUID) throws -> ClipboardEntry? {
        var descriptor = FetchDescriptor<ClipboardEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func applyLimits(now: Date) throws {
        var unpinned = newestFirst
        unpinned.predicate = #Predicate { !$0.isPinned }
        let cutoff = now.addingTimeInterval(-ClipboardRetention.maxAge)
        for (index, entry) in try modelContext.fetch(unpinned).enumerated()
        where index >= ClipboardRetention.maxUnpinned || entry.capturedAt < cutoff {
            modelContext.delete(entry)
        }
    }
}
