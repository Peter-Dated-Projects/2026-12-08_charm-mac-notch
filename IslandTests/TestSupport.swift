import Foundation
import SwiftData
import XCTest
@testable import Island

@MainActor
enum TestSupport {
    /// A fresh, empty, in-memory history store.
    static func repository() throws -> SwiftDataClipboardRepository {
        SwiftDataClipboardRepository(modelContainer: try PersistenceContainer.make(inMemory: true))
    }

    /// Preferences backed by a throwaway suite, removed when the test finishes.
    static func preferences(for testCase: XCTestCase) -> Preferences {
        let suiteName = "island.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        testCase.addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return Preferences(defaults: defaults)
    }

    static func clip(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> CapturedClip {
        try XCTUnwrap(CapturedClip(text), "expected capturable text", file: file, line: line)
    }

    /// Polls until `condition` holds, for state that settles on another task.
    static func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
