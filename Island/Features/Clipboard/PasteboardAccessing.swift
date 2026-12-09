import AppKit

/// Mirrors `NSPasteboard.AccessBehavior`: how macOS treats this app reading the clipboard on its own initiative.
enum PasteboardAccessBehavior: Equatable, Sendable {
    /// Never prompted yet. The first read shows the system alert.
    case `default`
    /// Each read shows the system alert.
    case ask
    case alwaysAllow
    case alwaysDeny
}

/// The only route to the system pasteboard, so tests and demo mode can substitute a fake.
@MainActor
protocol PasteboardAccessing: AnyObject {
    /// Increments on every pasteboard change. Reading it never prompts.
    var changeCount: Int { get }
    var accessBehavior: PasteboardAccessBehavior { get }
    /// Whether the pasteboard holds text or a web URL. Detection only: it never reads contents or shows the alert.
    func hasSupportedContent() async -> Bool
    /// Reads the text. Under `.ask` or `.default` this shows the system paste alert; nil means no text, or declined.
    func readString() async -> String?
    /// Replaces the contents and returns the resulting change count.
    func write(_ string: String) -> Int
}

/// The real general pasteboard.
final class SystemPasteboard: PasteboardAccessing {
    private let pasteboard = NSPasteboard.general

    var changeCount: Int { pasteboard.changeCount }

    var accessBehavior: PasteboardAccessBehavior {
        switch pasteboard.accessBehavior {
        case .default: .default
        case .ask: .ask
        case .alwaysAllow: .alwaysAllow
        case .alwaysDeny: .alwaysDeny
        // An unrecognised future value is treated as the most cautious readable state.
        @unknown default: .ask
        }
    }

    func hasSupportedContent() async -> Bool {
        // Text of any kind matches probableWebSearch and a URL matches probableWebURL. Images and files make
        // detection throw, which correctly reads as "nothing here for us".
        let wanted: Set<PartialKeyPath<NSPasteboard.DetectedValues>> = [\.probableWebURL, \.probableWebSearch]
        let found = try? await pasteboard.detectedPatterns(for: wanted)
        return found?.isEmpty == false
    }

    func readString() async -> String? {
        // Off the main actor: while the system paste alert is showing, this call does not return.
        await Task.detached { NSPasteboard.general.string(forType: .string) }.value
    }

    func write(_ string: String) -> Int {
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        return pasteboard.changeCount
    }
}

/// In-memory stand-in used by unit tests, UI tests and demo mode. It never touches the system pasteboard.
final class FakePasteboard: PasteboardAccessing {
    private(set) var changeCount = 0
    var accessBehavior: PasteboardAccessBehavior = .alwaysAllow
    /// Current contents. Nil models something Island does not capture, such as an image or a file.
    private(set) var string: String?
    /// Models the user choosing "Don't Allow" on the system paste alert.
    var declinesReads = false

    private(set) var readAttempts = 0
    private(set) var detectionAttempts = 0

    /// Models another app copying something.
    func simulateCopy(_ string: String?) {
        self.string = string
        changeCount += 1
    }

    func hasSupportedContent() async -> Bool {
        detectionAttempts += 1
        return string != nil
    }

    func readString() async -> String? {
        readAttempts += 1
        return declinesReads || accessBehavior == .alwaysDeny ? nil : string
    }

    func write(_ string: String) -> Int {
        self.string = string
        changeCount += 1
        return changeCount
    }
}
