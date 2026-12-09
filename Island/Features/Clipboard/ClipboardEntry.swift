import Foundation
import SwiftData

enum ClipboardContentType: String, Codable, Sendable {
    case text
    case url
}

/// A history entry as the UI sees it: a plain value, safe to pass between actors.
struct ClipboardItem: Identifiable, Equatable, Sendable {
    let id: UUID
    var text: String
    var contentType: ClipboardContentType
    var capturedAt: Date
    var isPinned: Bool

    /// One readable line for the list. The full text is untouched and is what gets copied back.
    var preview: String {
        let firstLine = text.split(whereSeparator: \.isNewline)
            .lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        return String(firstLine.prefix(200))
    }

    /// Relative for the last week ("now", "5m", "3h", "2d"), then a calendar date.
    func timeLabel(now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(capturedAt))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        case ..<604_800: return "\(Int(seconds / 86_400))d"
        default: return capturedAt.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}

/// The stored row. Deliberately holds nothing about the source app or other pasteboard metadata.
@Model
final class ClipboardEntry {
    @Attribute(.unique) var id: UUID
    var text: String
    var contentTypeRaw: String
    var capturedAt: Date
    var isPinned: Bool

    init(id: UUID = UUID(), text: String, contentType: ClipboardContentType, capturedAt: Date, isPinned: Bool = false) {
        self.id = id
        self.text = text
        self.contentTypeRaw = contentType.rawValue
        self.capturedAt = capturedAt
        self.isPinned = isPinned
    }

    var item: ClipboardItem {
        ClipboardItem(
            id: id,
            text: text,
            contentType: ClipboardContentType(rawValue: contentTypeRaw) ?? .text,
            capturedAt: capturedAt,
            isPinned: isPinned
        )
    }
}

/// Text read from the pasteboard that passed the "worth storing" checks.
struct CapturedClip: Equatable, Sendable {
    /// Larger copies are skipped rather than truncated, so copying an entry back never returns partial data.
    static let maxBytes = 1_000_000

    let text: String
    let contentType: ClipboardContentType

    /// Nil for empty or whitespace-only text and for anything over `maxBytes`.
    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, raw.utf8.count <= Self.maxBytes else { return nil }
        text = raw
        contentType = Self.isWebURL(trimmed) ? .url : .text
    }

    /// True only when the whole string is a single http or https URL with a host.
    private static func isWebURL(_ string: String) -> Bool {
        guard !string.contains(where: \.isWhitespace),
              let components = URLComponents(string: string),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host
        else { return false }
        return !host.isEmpty
    }
}
