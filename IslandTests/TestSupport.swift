import Foundation
import XCTest
@testable import Island

@MainActor
enum TestSupport {
    /// Preferences backed by a throwaway suite, removed when the test finishes.
    static func preferences(for testCase: XCTestCase) -> Preferences {
        let suiteName = "island.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        testCase.addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return Preferences(defaults: defaults)
    }

    /// A test or demo environment. Its throwaway Files folder is deleted when the test finishes.
    static func environment(_ arguments: [String], for testCase: XCTestCase) throws -> AppEnvironment {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: arguments, environment: ProcessInfo.processInfo.environment))
        // Files and GIFs share one throwaway folder; test launches never get the real ones.
        let folder = environment.files.directory.deletingLastPathComponent()
        precondition(folder.path.hasPrefix(FileManager.default.temporaryDirectory.path), "tests must use a throwaway folder")
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return environment
    }

    /// A fresh, empty folder, deleted when the test finishes.
    static func temporaryDirectory(for testCase: XCTestCase) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("island.tests.\(UUID().uuidString)", isDirectory: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Polls until `condition` holds, for state that settles on another task.
    static func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
