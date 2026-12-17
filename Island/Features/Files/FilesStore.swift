import AppKit
import Observation
import UniformTypeIdentifiers

/// One file or folder kept in the Files module.
struct ShelfItem: Identifiable, Equatable {
    /// The name of the item's own folder in the store's directory: the time it was added, then a random suffix.
    let id: String
    /// The kept copy under its original name or, for a linked item, the original itself.
    let url: URL
    let addedAt: Date
    /// Bytes, or nil for a folder, a package, or a linked original that isn't there.
    let size: Int64?
    /// True when the item is a link to a file on another disk rather than a copy of it.
    let isLinked: Bool
    /// A silent, tile-sized video for display only. The GIF at `url` is always used for sharing.
    let previewURL: URL?

    var name: String { url.lastPathComponent }
}

/// Files dropped on the island, kept until the user removes them.
///
/// Each one gets its own folder inside `directory`, so it keeps its name and two files with the same name never
/// collide. A file on the same disk is copied, which APFS does as a clone: instant, no extra space until one side
/// changes, and it stays put when the original moves or is deleted. A file on another disk, such as an external
/// drive, would be a real copy, so it is linked instead and is unavailable while that disk is away. The GIFs
/// shelf always keeps a local GIF, optimized for sharing, plus a small video preview when possible.
@MainActor
@Observable
final class FilesStore {
    private(set) var items: [ShelfItem] = []
    /// True while dropped files are still being read, copied, or encoded.
    var isAdding: Bool { pendingAdds > 0 }
    private var pendingAdds = 0
    private(set) var errorMessage: String?

    @ObservationIgnored let directory: URL
    /// The kinds of file kept here, such as GIFs only. Empty keeps anything.
    @ObservationIgnored let accepts: [UTType]
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let onSameVolume: @Sendable (URL, URL) -> Bool

    /// `onSameVolume` decides copy or link. Injected because tests have no second disk to drop from.
    init(
        directory: URL,
        accepts: [UTType] = [],
        now: @escaping () -> Date = Date.init,
        onSameVolume: @escaping @Sendable (URL, URL) -> Bool = { FilesStore.onSameVolume($0, $1) }
    ) {
        self.directory = directory
        self.accepts = accepts
        self.now = now
        self.onSameVolume = onSameVolume
    }

    /// Whether two locations are on one volume, so a copy between them is an APFS clone. Unknown counts as no:
    /// a link costs nothing, and a mistaken copy could be gigabytes.
    nonisolated static func onSameVolume(_ a: URL, _ b: URL) -> Bool {
        let first = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let second = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        guard let first, let second else { return false }
        return first.isEqual(second)
    }

    /// `~/Library/Application Support/Island/<name>`. "Island" is the app's original name, kept so the folder
    /// doesn't move.
    static func defaultDirectory(_ name: String = "Files") throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Island/\(name)", isDirectory: true)
    }

    var totalSize: Int64 { items.compactMap(\.size).reduce(0, +) }

    // MARK: Loading

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        items = folders.compactMap(Self.item(in:)).sorted { $0.addedAt > $1.addedAt }
    }

    private static func item(in folder: URL) -> ShelfItem? {
        let id = folder.lastPathComponent
        guard let millis = id.split(separator: "-").first.flatMap({ Int64($0) }),
              let stored = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .first(where: { !$0.lastPathComponent.hasPrefix(".") })
        else { return nil }
        let link = try? FileManager.default.destinationOfSymbolicLink(atPath: stored.path)
        let file = link.map { URL(fileURLWithPath: $0) } ?? stored
        let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        let size = values?.isDirectory == true ? nil : values?.fileSize.map(Int64.init)
        let preview = folder.appendingPathComponent(GIFStorage.previewName)
        return ShelfItem(
            id: id, url: file, addedAt: Date(timeIntervalSince1970: Double(millis) / 1000), size: size,
            isLinked: link != nil, previewURL: FileManager.default.fileExists(atPath: preview.path) ? preview : nil
        )
    }

    // MARK: Adding

    /// The kinds of drop `receive` reads: files, and GIF images dragged straight out of a web page.
    static let droppableTypes: [UTType] = [.fileURL, .gif]

    /// Takes the files out of a drop and adds them. Anything else, such as a web link, is ignored.
    ///
    /// SwiftUI hands a dropped GIF file over as a GIF rather than as a file, so a GIF is asked for in place: that
    /// gives back the original file, with its name, when there is one. A GIF dragged out of a web page has no file,
    /// so its data is written to a staging file first.
    func receive(_ providers: [NSItemProvider]) {
        let wanted = providers.filter { provider in Self.droppableTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) } }
        guard !wanted.isEmpty else { return }
        pendingAdds += 1
        Task {
            // Beside the store's folder, so the staged file is on the same disk and gets copied, never linked.
            let staging = directory.deletingLastPathComponent().appendingPathComponent(".drop-\(UUID().uuidString)", isDirectory: true)
            defer {
                try? FileManager.default.removeItem(at: staging)
                pendingAdds -= 1
            }
            var urls: [URL] = []
            for provider in wanted {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = await Self.fileURL(from: provider) { urls.append(url) }
                } else if let url = await Self.gifFileInPlace(from: provider) {
                    urls.append(url)
                } else if let data = await Self.gifData(from: provider) {
                    let name = (provider.suggestedName ?? "GIF").replacingOccurrences(of: "/", with: "-")
                    let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    let url = folder.appendingPathComponent(name.lowercased().hasSuffix(".gif") ? name : name + ".gif")
                    if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                       (try? data.write(to: url)) != nil {
                        urls.append(url)
                    }
                }
            }
            await add(urls)
        }
    }

    private nonisolated static func gifFileInPlace(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: UTType.gif.identifier) { url, isInPlace, _ in
                continuation.resume(returning: isInPlace ? url : nil)
            }
        }
    }

    private nonisolated static func gifData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.gif.identifier) { data, _ in continuation.resume(returning: data) }
        }
    }

    private nonisolated static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    /// Copies each file or folder in. A file already kept here (dragged out of the list and back onto the island)
    /// is skipped rather than kept twice, and so is anything this store doesn't accept.
    func add(_ urls: [URL]) async {
        let root = directory.standardizedFileURL.path + "/"
        let fresh = urls.filter { $0.isFileURL && !$0.standardizedFileURL.path.hasPrefix(root) }
        let sources = fresh.filter(isAccepted)
        let refused = fresh.filter { !isAccepted($0) }.map(\.lastPathComponent)
        guard !sources.isEmpty else {
            if !refused.isEmpty { errorMessage = refusal(refused) }
            return
        }
        pendingAdds += 1
        defer { pendingAdds -= 1 }
        let directory = directory
        let onSameVolume = onSameVolume
        let keepsGIFs = accepts == [.gif]
        let stamp = Int64(now().timeIntervalSince1970 * 1000)
        let failed = await Task.detached(priority: .utility) {
            var failed: [String] = []
            for (index, source) in sources.enumerated() {
                // A millisecond apart, counting down, so a newest-first list shows a batch in the order it was dropped.
                // Checked first, or a link would happily point at nothing.
                guard (try? source.checkResourceIsReachable()) == true else {
                    failed.append(source.lastPathComponent)
                    continue
                }
                let id = "\(stamp - Int64(index))-\(UUID().uuidString)"
                let folder = directory.appendingPathComponent(id, isDirectory: true)
                // Publish the GIF and preview together. A reload during encoding ignores the hidden folder.
                let working = keepsGIFs ? directory.appendingPathComponent(".import-\(id)", isDirectory: true) : folder
                do {
                    try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
                    let kept = working.appendingPathComponent(source.lastPathComponent)
                    if keepsGIFs {
                        try await GIFStorage.keep(source, at: kept)
                        try FileManager.default.moveItem(at: working, to: folder)
                    } else if onSameVolume(source, directory) {
                        try FileManager.default.copyItem(at: source, to: kept)
                    } else {
                        try FileManager.default.createSymbolicLink(at: kept, withDestinationURL: source)
                    }
                } catch {
                    try? FileManager.default.removeItem(at: working)
                    failed.append(source.lastPathComponent)
                }
            }
            return failed
        }.value
        errorMessage = !failed.isEmpty ? "Couldn't add \(failed.joined(separator: ", "))." : refused.isEmpty ? nil : refusal(refused)
        reload()
    }

    private func isAccepted(_ url: URL) -> Bool {
        guard !accepts.isEmpty else { return true }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
        return type.map { type in accepts.contains { type.conforms(to: $0) } } ?? false
    }

    private func refusal(_ names: [String]) -> String {
        let kind = accepts.first?.preferredFilenameExtension?.uppercased() ?? "kept here"
        return "Skipped \(names.joined(separator: ", ")): only \(kind)s go here."
    }

    func dismissError() {
        errorMessage = nil
    }

    // MARK: Removing

    func remove(_ item: ShelfItem) {
        delete([item])
    }

    func clearAll() {
        delete(items)
    }

    private func delete(_ doomed: [ShelfItem]) {
        let failed = doomed.filter { item in
            (try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.id, isDirectory: true))) == nil
        }
        errorMessage = failed.isEmpty ? nil : "Couldn't remove \(failed.map(\.name).joined(separator: ", "))."
        reload()
    }
}
