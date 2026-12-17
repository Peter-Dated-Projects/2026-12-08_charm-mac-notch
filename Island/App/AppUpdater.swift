import AppKit
import CryptoKit
import Foundation
import Observation

/// major.minor.patch. Major and minor are set by hand in the project; `./frieren.sh publish` picks the patch.
struct SemanticVersion: Comparable, Sendable, CustomStringConvertible {
    let major: Int
    let minor: Int
    /// -1 for a build made outside `publish`, which carries only major.minor and so comes before x.y.0.
    let patch: Int

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        major = parts[0]!
        minor = parts[1]!
        patch = parts.count == 3 ? parts[2]! : -1
    }

    static func < (a: Self, b: Self) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
    var description: String { patch < 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)" }
}

/// A published release, as the feed describes it, before anything is downloaded.
struct Release: Equatable, Sendable {
    let version: SemanticVersion
    let notes: String
    let diskImage: URL
    let signature: URL

    var title: String { version.description }
}

/// A verified copy of the new app, waiting in the updates folder to replace the running one.
struct StagedUpdate: Equatable, Sendable {
    let app: URL
    let release: Release
}

protocol ReleaseFeed: Sendable {
    /// The newest published release, or nil if there is none.
    func latest() async throws -> Release?
}

/// The latest non-draft, non-prerelease release of a public GitHub repository, as `./frieren.sh publish` creates it:
/// tagged `v<major>.<minor>.<patch>`, with `Charm-Notch.dmg` and its Ed25519 signature `Charm-Notch.dmg.sig` attached.
struct GitHubReleaseFeed: ReleaseFeed {
    static let diskImageName = "Charm-Notch.dmg"
    let repository: String

    func latest() async throws -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil } // nothing published yet
        guard status == 200 else { throw UpdateError.feed(status) }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> Release? {
        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }
            let tag_name: String
            let body: String?
            let assets: [Asset]
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.tag_name.hasPrefix("v"), payload.tag_name.split(separator: ".").count == 3,
              let version = SemanticVersion(String(payload.tag_name.dropFirst())) else { return nil }
        func asset(_ name: String) -> URL? {
            payload.assets.first { $0.name == name && $0.browser_download_url.scheme == "https" }?.browser_download_url
        }
        guard let diskImage = asset(diskImageName), let signature = asset(diskImageName + ".sig") else { return nil }
        return Release(version: version, notes: payload.body ?? "", diskImage: diskImage, signature: signature)
    }
}

enum UpdateError: LocalizedError {
    case feed(Int)
    case badSignature
    case unexpectedApp
    case tool(String, Int32)
    case cannotReplace(URL)

    var errorDescription: String? {
        switch self {
        case .feed(let status): "GitHub answered \(status)."
        case .badSignature: "The download's signature doesn't match, so it wasn't installed."
        case .unexpectedApp: "The download isn't a newer Charm Notch, so it wasn't installed."
        case let .tool(name, status): "\(name) failed (\(status))."
        case .cannotReplace(let app):
            "Charm Notch can't replace itself in \(app.deletingLastPathComponent().path). Move it to Applications, or install the update by hand."
        }
    }
}

/// Downloads, verifies and unpacks an update, and swaps it in for the running app.
struct UpdateInstaller: Sendable {
    /// Wiped before each download and after an install.
    let directory: URL
    let publicKey: Curve25519.Signing.PublicKey
    let bundleIdentifier: String
    /// The app's name inside the disk image.
    var appName = "Charm Notch.app"

    static func defaultDirectory() throws -> URL {
        try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("app.charm.Island/Updates", isDirectory: true)
    }

    func stage(_ release: Release) async throws -> StagedUpdate {
        let files = FileManager.default
        try? files.removeItem(at: directory)
        let work = directory.appendingPathComponent(release.title, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)

        let (signatureText, _) = try await URLSession.shared.data(from: release.signature)
        let (download, _) = try await URLSession.shared.download(from: release.diskImage)
        let diskImage = work.appendingPathComponent("update.dmg")
        try files.moveItem(at: download, to: diskImage)
        // Checked before mounting, so nothing unsigned is ever opened.
        let encoded = String(decoding: signatureText, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let signature = Data(base64Encoded: encoded),
              publicKey.isValidSignature(signature, for: try Data(contentsOf: diskImage, options: .alwaysMapped)) else {
            throw UpdateError.badSignature
        }

        let mount = work.appendingPathComponent("mount", isDirectory: true)
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        try await Self.run("/usr/bin/hdiutil", ["attach", diskImage.path, "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path])
        let app = work.appendingPathComponent(appName)
        do {
            try await Self.run("/usr/bin/ditto", [mount.appendingPathComponent(appName).path, app.path])
        } catch {
            try? await Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            throw error
        }
        try? await Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        try? files.removeItem(at: diskImage)

        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleIdentifier,
              (info?["CFBundleShortVersionString"] as? String).flatMap(SemanticVersion.init) == release.version else {
            throw UpdateError.unexpectedApp
        }
        return StagedUpdate(app: app, release: release)
    }

    /// Swaps the whole bundle in one rename, so a failure leaves the old app as it was. Returns the app to open.
    func install(_ update: StagedUpdate, replacing current: URL) throws -> URL {
        let files = FileManager.default
        let parent = current.deletingLastPathComponent()
        // A translocated or disk-image copy sits on a read-only volume.
        let readOnly = (try? current.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? true
        guard !readOnly, files.isWritableFile(atPath: parent.path) else { throw UpdateError.cannotReplace(current) }

        // Copied beside the app first: the swap needs both on one volume.
        let incoming = parent.appendingPathComponent(".\(current.lastPathComponent).update")
        try? files.removeItem(at: incoming)
        try files.copyItem(at: update.app, to: incoming)
        guard renameatx_np(AT_FDCWD, incoming.path, AT_FDCWD, current.path, UInt32(RENAME_SWAP)) == 0 else {
            let code = errno
            try? files.removeItem(at: incoming)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        // `incoming` now holds the old app.
        if (try? files.removeItem(at: incoming)) == nil { try? files.trashItem(at: incoming, resultingItemURL: nil) }
        try? files.removeItem(at: directory)
        return current
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdateError.tool(URL(fileURLWithPath: tool).lastPathComponent, finished.terminationStatus))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}

/// Opens the updated app once this process has gone, so the two never hold the shortcut or the menu bar at once.
enum AppRelauncher {
    /// Waits up to a minute for the old process, then opens the app. Values travel as arguments, never as script.
    static let script = #"i=0; while /bin/kill -0 "$1" 2>/dev/null && [ "$i" -lt 300 ]; do /bin/sleep 0.2; i=$((i+1)); done; exec "$3" "$2""#

    @discardableResult
    static func spawn(waitingFor pid: Int32, thenOpen app: URL, with opener: String = "/usr/bin/open") throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "charm-notch-relaunch", String(pid), app.path, opener]
        try process.run()
        return process
    }

    @MainActor
    static func relaunch(_ app: URL) throws {
        try spawn(waitingFor: ProcessInfo.processInfo.processIdentifier, thenOpen: app)
        NSApp.terminate(nil)
    }
}

/// Finds a newer release, downloads and verifies it in the background, then installs it when asked.
@MainActor
@Observable
final class AppUpdater {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case downloading(String)
        case ready(String)
        case installing
        case failed(String)

        var summary: String {
            switch self {
            case .idle: "Not checked yet"
            case .checking: "Checking…"
            case .upToDate: "Up to date"
            case .downloading(let title): "Downloading \(title)…"
            case .ready(let title): "\(title) is ready to install"
            case .installing: "Installing…"
            case .failed(let message): message
            }
        }
    }

    private(set) var status: Status = .idle
    private(set) var staged: StagedUpdate?
    var isBusy: Bool {
        switch status {
        case .checking, .downloading, .installing: true
        case .idle, .upToDate, .ready, .failed: false
        }
    }

    /// A verified update is waiting. Called after every check that finds one.
    @ObservationIgnored var onReady: ((StagedUpdate) -> Void)?
    @ObservationIgnored private let feed: ReleaseFeed
    @ObservationIgnored private let installer: UpdateInstaller
    @ObservationIgnored private let currentApp: URL
    @ObservationIgnored private let currentVersion: SemanticVersion
    @ObservationIgnored private let relaunch: @MainActor (URL) throws -> Void
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(feed: ReleaseFeed, installer: UpdateInstaller, currentApp: URL, currentVersion: SemanticVersion,
         relaunch: @escaping @MainActor (URL) throws -> Void) {
        self.feed = feed
        self.installer = installer
        self.currentApp = currentApp
        self.currentVersion = currentVersion
        self.relaunch = relaunch
    }

    /// Checks shortly after launch, then every few hours.
    func startChecking(every interval: Duration = .seconds(6 * 60 * 60)) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func check() async {
        guard !isBusy else { return }
        status = .checking
        do {
            guard let release = try await feed.latest(), release.version > currentVersion else {
                status = .upToDate
                return
            }
            if staged?.release != release {
                staged = nil
                status = .downloading(release.title)
                staged = try await installer.stage(release)
            }
            guard let staged else { return }
            status = .ready(release.title)
            onReady?(staged)
        } catch {
            status = .failed("Couldn't update: \(error.localizedDescription)")
        }
    }

    /// Replaces this copy of Charm Notch and reopens it. Quits the app on success.
    func install() {
        guard let staged, !isBusy else { return }
        status = .installing
        do {
            let app = try installer.install(staged, replacing: currentApp)
            self.staged = nil
            try relaunch(app)
        } catch {
            status = .failed("Couldn't install: \(error.localizedDescription)")
        }
    }
}
