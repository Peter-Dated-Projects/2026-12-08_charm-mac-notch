import Darwin
import Foundation

/// An explicit, backup-first migration. Nothing runs at launch. The folder swap keeps the same item ID and path,
/// and readers see either the old item or its complete replacement, never a half-written GIF or preview.
enum GIFShelfMigration {
    struct Report {
        let backup: URL
        var migrated = 0
        var compressed = 0
        var previews = 0
        var skipped = 0
        var failed = 0
    }

    static func run(directory: URL) async throws -> Report {
        let files = FileManager.default
        guard try isDirectory(directory) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let backup = directory.deletingLastPathComponent()
            .appendingPathComponent("GIFs-backup-\(UUID().uuidString)", isDirectory: true)
        try files.copyItem(at: directory, to: backup)
        var report = Report(backup: backup)

        let items = try files.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        for saved in items {
            let id = saved.lastPathComponent
            do {
                guard let stamp = id.split(separator: "-").first, Int64(stamp) != nil,
                      try isDirectory(saved), !isProcessed(saved) else {
                    report.skipped += 1
                    continue
                }
                let entries = try files.contentsOfDirectory(at: saved, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                guard entries.count == 1, let source = entries.first, GIFStorage.isGIF(source) else {
                    report.skipped += 1
                    continue
                }
                let current = directory.appendingPathComponent(id, isDirectory: true)
                let staging = directory.appendingPathComponent(".migrate-\(UUID().uuidString)", isDirectory: true)
                try files.createDirectory(at: staging, withIntermediateDirectories: false)
                defer { try? files.removeItem(at: staging) }

                let compressed = try await GIFStorage.keep(source, at: staging.appendingPathComponent(source.lastPathComponent))
                let preview = files.fileExists(atPath: staging.appendingPathComponent(GIFStorage.previewName).path)
                // A drop or removal may happen while encoding. Only publish over the backed-up item.
                let liveFile = current.appendingPathComponent(source.lastPathComponent)
                guard (try? isDirectory(current)) == true, !isProcessed(current), matchesBackup(liveFile, source) else {
                    report.skipped += 1
                    continue
                }
                try swap(staging, current)
                report.migrated += 1
                if compressed { report.compressed += 1 }
                if preview { report.previews += 1 }
            } catch {
                report.failed += 1
            }
        }
        return report
    }

    private static func isDirectory(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private static func isProcessed(_ folder: URL) -> Bool {
        let files = FileManager.default
        return [GIFStorage.importMarker, GIFStorage.previewName].contains { name in
            files.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
    }

    private static func matchesBackup(_ live: URL, _ saved: URL) -> Bool {
        let files = FileManager.default
        let liveLink = try? files.destinationOfSymbolicLink(atPath: live.path)
        let savedLink = try? files.destinationOfSymbolicLink(atPath: saved.path)
        if liveLink != nil || savedLink != nil { return liveLink == savedLink }
        return files.contentsEqual(atPath: live.path, andPath: saved.path)
    }

    private static func swap(_ first: URL, _ second: URL) throws {
        let result = first.withUnsafeFileSystemRepresentation { a in
            second.withUnsafeFileSystemRepresentation { b in
                renameatx_np(AT_FDCWD, a, AT_FDCWD, b, UInt32(RENAME_SWAP))
            }
        }
        if result != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}
