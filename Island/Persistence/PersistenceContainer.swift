import Foundation
import SwiftData

/// Builds the SwiftData container for clipboard history. Local only: there is no CloudKit or sync configuration.
enum PersistenceContainer {
    /// - Parameters:
    ///   - inMemory: nothing touches disk; each call returns an independent, empty store.
    ///   - url: overrides the on-disk location. Used by tests that check persistence across reloads.
    static func make(inMemory: Bool, url: URL? = nil) throws -> ModelContainer {
        // The schema has one version so far. SwiftData's automatic lightweight migration covers additive
        // changes; give the schema a VersionedSchema and a SchemaMigrationPlan here before a breaking one.
        let schema = Schema([ClipboardEntry.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            configuration = ModelConfiguration(schema: schema, url: try url ?? defaultStoreURL())
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// `~/Library/Application Support/Island/Clipboard.store`.
    /// Explicit because an unsandboxed app's default is a `default.store` shared with every other such app.
    static func defaultStoreURL() throws -> URL {
        let directory = try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Island", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("Clipboard.store")
    }
}
