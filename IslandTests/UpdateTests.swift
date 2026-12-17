import CryptoKit
import XCTest
@testable import Island

private struct FakeFeed: ReleaseFeed {
    let release: Release?
    func latest() async throws -> Release? { release }
}

@MainActor
final class UpdateTests: XCTestCase {
    private let bundleID = "app.charm.Island.update-test"
    /// Not ".app": macOS would list every stand-in in Launchpad and Open With.
    private let appName = "Stand-in.bundle"
    private let key = Curve25519.Signing.PrivateKey()
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CharmNotchUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { [root] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root!.appendingPathComponent("Applications").path)
            try? FileManager.default.removeItem(at: root!)
        }
    }

    /// A stand-in app bundle: just an Info.plist and one marker file.
    private func makeApp(at url: URL, version: String, identifier: String? = nil, marker: String) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: NSDictionary = ["CFBundleIdentifier": identifier ?? bundleID, "CFBundleVersion": "4", "CFBundleShortVersionString": version]
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try Data(marker.utf8).write(to: contents.appendingPathComponent(marker))
    }

    /// A signed disk image laid out as `./frieren.sh publish` makes it.
    private func publish(_ version: String, identifier: String? = nil, signedBy signer: Curve25519.Signing.PrivateKey? = nil) throws -> Release {
        let source = root.appendingPathComponent("source-\(version)", isDirectory: true)
        try makeApp(at: source.appendingPathComponent(appName), version: version, identifier: identifier, marker: "new")
        let dmg = root.appendingPathComponent("Charm-Notch-\(version).dmg")
        let hdiutil = Process()
        hdiutil.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        hdiutil.arguments = ["create", "-quiet", "-volname", "Update Test", "-srcfolder", source.path, "-format", "UDZO", dmg.path]
        try hdiutil.run()
        hdiutil.waitUntilExit()
        XCTAssertEqual(hdiutil.terminationStatus, 0)
        let signature = dmg.appendingPathExtension("sig")
        let signed = try (signer ?? key).signature(for: Data(contentsOf: dmg))
        try Data(signed.base64EncodedString().utf8).write(to: signature)
        return Release(version: SemanticVersion(version)!, notes: "Faster.", diskImage: dmg, signature: signature)
    }

    private func updater(_ release: Release?, current: URL, version: String = "1.0",
                         relaunched: @escaping (URL) -> Void = { _ in }) -> AppUpdater {
        let installer = UpdateInstaller(directory: root.appendingPathComponent("Updates"), publicKey: key.publicKey, bundleIdentifier: bundleID, appName: appName)
        return AppUpdater(feed: FakeFeed(release: release), installer: installer, currentApp: current, currentVersion: SemanticVersion(version)!,
                          relaunch: { relaunched($0) })
    }

    func testANewerReleaseIsDownloadedVerifiedInstalledAndRelaunched() async throws {
        let current = root.appendingPathComponent("Applications/\(appName)")
        try makeApp(at: current, version: "1.0", marker: "old")
        let release = try publish("1.0.1")
        var relaunched: URL?
        var offered: [StagedUpdate] = []
        let updater = updater(release, current: current) { relaunched = $0 }
        updater.onReady = { offered.append($0) }

        await updater.check()
        XCTAssertEqual(updater.status, .ready("1.0.1"))
        XCTAssertEqual(offered.map(\.release), [release])
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.appendingPathComponent("Contents/old").path), "nothing changes before Install")
        await updater.check()
        XCTAssertEqual(offered.count, 2, "a second check reuses the download")

        updater.install()
        XCTAssertEqual(relaunched, current)
        let info = NSDictionary(contentsOf: current.appendingPathComponent("Contents/Info.plist"))
        XCTAssertEqual(info?["CFBundleShortVersionString"] as? String, "1.0.1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.appendingPathComponent("Contents/new").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.appendingPathComponent("Contents/old").path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: current.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers, [appName], "the old app and the staging copy are gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Updates").path))
    }

    func testOlderOrSameBuildsAreNotDownloaded() async throws {
        let missing = root.appendingPathComponent("missing.dmg")
        for (installed, published) in [("1.0.2", "1.0.2"), ("1.0.2", "1.0.1"), ("1.0", "0.9.9")] {
            let release = Release(version: SemanticVersion(published)!, notes: "", diskImage: missing, signature: missing)
            let updater = updater(release, current: root.appendingPathComponent(appName), version: installed)
            await updater.check()
            XCTAssertEqual(updater.status, .upToDate)
            XCTAssertNil(updater.staged)
        }
    }

    func testAWrongSignatureOrAnotherAppIsRefused() async throws {
        let current = root.appendingPathComponent("Applications/\(appName)")
        try makeApp(at: current, version: "1.0", marker: "old")
        let forged = updater(try publish("1.0.1", signedBy: Curve25519.Signing.PrivateKey()), current: current)
        await forged.check()
        XCTAssertEqual(forged.status, .failed("Couldn't update: \(UpdateError.badSignature.localizedDescription)"))
        XCTAssertNil(forged.staged)

        let other = updater(try publish("1.1.0", identifier: "com.example.other"), current: current)
        await other.check()
        XCTAssertEqual(other.status, .failed("Couldn't update: \(UpdateError.unexpectedApp.localizedDescription)"))
        XCTAssertNil(other.staged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.appendingPathComponent("Contents/old").path))
    }

    func testAnAppItCantReplaceIsLeftAlone() async throws {
        let folder = root.appendingPathComponent("Applications", isDirectory: true)
        let current = folder.appendingPathComponent(appName)
        try makeApp(at: current, version: "1.0", marker: "old")
        var relaunched = false
        let updater = updater(try publish("2.0.0"), current: current) { _ in relaunched = true }
        await updater.check()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        updater.install()
        guard case .failed = updater.status else { return XCTFail("expected a failure, got \(updater.status)") }
        XCTAssertFalse(relaunched)
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.appendingPathComponent("Contents/old").path))
    }

    func testGitHubReleasesAreReadFromTheTagAndAssets() throws {
        func payload(tag: String, url: String = "https://github.com/o/r/releases/download/x") -> Data {
            Data("""
            {"tag_name": "\(tag)", "body": "Notes", "assets": [
              {"name": "Charm-Notch.dmg", "browser_download_url": "\(url)/Charm-Notch.dmg"},
              {"name": "Charm-Notch.dmg.sig", "browser_download_url": "\(url)/Charm-Notch.dmg.sig"}]}
            """.utf8)
        }
        let release = try XCTUnwrap(GitHubReleaseFeed.parse(payload(tag: "v1.2.17")))
        XCTAssertEqual(release.version, SemanticVersion("1.2.17"))
        XCTAssertGreaterThan(release.version, SemanticVersion("1.2.9")!, "compared as numbers, not text")
        XCTAssertGreaterThan(SemanticVersion("1.0.0")!, SemanticVersion("1.0")!, "an unpublished 1.0 build updates to 1.0.0")
        XCTAssertLessThan(SemanticVersion("1.0")!, SemanticVersion("1.1")!)
        XCTAssertEqual(SemanticVersion("1.0")?.description, "1.0")
        XCTAssertEqual(release.signature.lastPathComponent, "Charm-Notch.dmg.sig")
        for tag in ["v1.2", "1.2.3", "v1.2.3-beta", "v1.-2.3"] {
            XCTAssertNil(try GitHubReleaseFeed.parse(payload(tag: tag)), tag)
        }
        XCTAssertNil(try GitHubReleaseFeed.parse(payload(tag: "v1.2.3", url: "http://example.com")), "only https downloads")
    }

    func testTheRelauncherWaitsForTheOldProcessToExit() async throws {
        let old = Process()
        old.executableURL = URL(fileURLWithPath: "/bin/sleep")
        old.arguments = ["1"]
        try old.run()
        let opened = root.appendingPathComponent("opened")
        let helper = try AppRelauncher.spawn(waitingFor: old.processIdentifier, thenOpen: opened, with: "/usr/bin/touch")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(FileManager.default.fileExists(atPath: opened.path), "opened while the old process was still running")
        old.waitUntilExit()
        helper.waitUntilExit()
        XCTAssertTrue(FileManager.default.fileExists(atPath: opened.path))
    }
}
