import Darwin
import Foundation

/// Entry point for `./frieren.sh migrate-gifs`; never launches the app or opens its other stores.
@main
struct GIFMigrationCommand {
    static func main() async {
        do {
            let files = FileManager.default
            let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            let shelf = support.appendingPathComponent("Island/GIFs", isDirectory: true)
            guard files.fileExists(atPath: shelf.path) else {
                print("No GIF shelf found at \(shelf.path). Nothing changed.")
                return
            }
            let report = try await GIFShelfMigration.run(directory: shelf)
            print("Backup: \(report.backup.path)")
            print("Migrated \(report.migrated) GIFs (\(report.compressed) compressed, \(report.previews) video previews). Skipped \(report.skipped), failed \(report.failed).")
            if report.failed > 0 { exit(EXIT_FAILURE) }
        } catch {
            FileHandle.standardError.write(Data("GIF migration stopped: \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
