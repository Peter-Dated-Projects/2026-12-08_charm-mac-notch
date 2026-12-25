import AppKit
import SwiftUI
import XCTest
@testable import Island

/// Pictures already decoded, so a slider doesn't wait on the same file again.
@MainActor private var pictures: [String: CGImage] = [:]

@MainActor
private func picture(_ url: URL) throws -> CGImage {
    let changed = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    let key = "\(url.path) \(changed?.timeIntervalSinceReferenceDate ?? 0)"
    if let known = pictures[key] { return known }
    let image = try ThemeFile.picture(at: url)
    pictures[key] = image
    return image
}

private func hex(_ color: RGB) -> String {
    String(format: "#%02X%02X%02X", Int((color.red * 255).rounded()), Int((color.green * 255).rounded()), Int((color.blue * 255).rounded()))
}

/// One state of the island, built once and kept, so a new theme only has to be drawn.
@MainActor
private final class Stage {
    let name: String
    let mode: ThemeStore.Mode
    /// The last picture taken, and the version of the theme it shows, so a change to the other one costs nothing.
    var drawn: (look: Data, png: Data)?
    private let tab: IslandTab?
    private let environment: AppEnvironment
    private var host = NSHostingView(rootView: AnyView(EmptyView()))
    private let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)

    init(_ name: String, tab: IslandTab?, mode: ThemeStore.Mode, for testCase: XCTestCase) async throws {
        self.name = name
        self.tab = tab
        self.mode = mode
        environment = try TestSupport.environment(["--ui-testing", "--demo-data", "--simulate-display=notched"], for: testCase)
        await environment.prepare()
        await environment.spotify.refresh()
        if let tab { environment.state.open(tab) }
    }

    func wear(_ theme: IslandTheme) {
        // Restarted each time, so a renderer left running for hours doesn't show it finished.
        if tab == .timer { environment.timer.start(duration: 15 * 60, remaining: 13 * 60 + 12) }
        environment.theme.setMode(mode)
        environment.theme.select(theme)
        environment.panelController.reposition()

        let body = environment.state.currentBody
        let margin = DesignTokens.shadowPadding
        let size = CGSize(width: body.width + 2 * margin, height: body.height + margin)
        // A new view each time: redrawing the old one fades its content in, and a quick capture catches it half-way.
        host = NSHostingView(rootView: AnyView(IslandRootView(state: environment.state, stores: environment.stores, isLive: false)
            .frame(width: size.width, height: size.height)
            .background(Color(white: 0.55))))
        host.frame = CGRect(origin: .zero, size: size)
        window.setContentSize(size)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
    }

    func capture() throws -> Data {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw ThemeFile.Problem(description: "nothing to draw \(name)") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw ThemeFile.Problem(description: "no PNG of \(name)") }
        return png
    }
}

private struct LabRequest: Decodable {
    var id: Int
    var out: String
    var theme: ThemeFile
}

extension SnapshotTests {
    /// One of the theme lab's two renderers, one for dark and one for light, so both are drawn at once. It stays
    /// running and redraws whenever the lab's server leaves a request in its folder, until the folder is removed or
    /// the server is gone. Skipped in an ordinary test run.
    func testThemeLabWorker() async throws {
        let variables = ProcessInfo.processInfo.environment
        guard let folder = variables["ISLAND_THEME_LAB_WORKER"], let images = variables["ISLAND_THEME_IMAGES"],
              let server = variables["ISLAND_THEME_LAB_PARENT"].flatMap(pid_t.init), let look = variables["ISLAND_THEME_LAB_LOOK"] else {
            throw XCTSkip("started by ./frieren.sh themes")
        }
        // Without this macOS naps an app with nothing on screen, and a redraw takes seconds.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "theme lab renderer")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let work = URL(fileURLWithPath: folder, isDirectory: true)
        let pictures = URL(fileURLWithPath: images, isDirectory: true)
        let isDark = look == "dark"
        if isDark {
            let builtIns = IslandTheme.builtIn.map(ThemeFile.init)
            try JSONEncoder().encode(builtIns).write(to: work.deletingLastPathComponent().appendingPathComponent("builtins.json"), options: .atomic)
        }

        // The same views in both, so the lab can set them side by side. Closed, the island is black either way.
        var tabs: [(String, IslandTab?)] = [("files", .files), ("spotify", .spotify), ("timer", .timer), ("voice", .voice)]
        if isDark { tabs.append(("collapsed", nil)) }
        var stages: [Stage] = []
        for (name, tab) in tabs {
            stages.append(try await Stage(isDark ? name : "\(name)-light", tab: tab, mode: isDark ? .dark : .light, for: self))
        }

        let request = work.appendingPathComponent("request.json")
        while FileManager.default.fileExists(atPath: folder), kill(server, 0) == 0 {
            guard let data = try? Data(contentsOf: request) else {
                try await Task.sleep(for: .milliseconds(10))
                continue
            }
            try FileManager.default.removeItem(at: request)
            let wanted = try JSONDecoder().decode(LabRequest.self, from: data)
            var problem = ""
            do {
                // The store ignores a theme with the id it already has.
                let theme = try wanted.theme.theme(id: "lab-\(wanted.id)") { try picture(pictures.appendingPathComponent($0)) }
                let out = URL(fileURLWithPath: wanted.out, isDirectory: true)
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                // Drawn again only if this version of the theme, or its picture, has changed.
                let version = isDark ? wanted.theme.dark : wanted.theme.light
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                var key = try encoder.encode(version)
                if let file = version.image?.file {
                    let changed = try FileManager.default.attributesOfItem(atPath: pictures.appendingPathComponent(file).path)[.modificationDate]
                    key.append(Data("\(String(describing: changed))".utf8))
                }
                let stale = stages.filter { $0.drawn?.look != key }
                if !stale.isEmpty {
                    stale.forEach { $0.wear(theme) }
                    try await Task.sleep(for: .milliseconds(30))
                    for stage in stale { stage.drawn = (key, try stage.capture()) }
                }
                for stage in stages {
                    try stage.drawn?.png.write(to: out.appendingPathComponent("\(stage.name).png"), options: .atomic)
                }
            } catch {
                problem = "\(error)"
            }
            try problem.write(to: work.appendingPathComponent("done-\(wanted.id)"), atomically: true, encoding: .utf8)
        }
    }
}
