import SwiftUI
import XCTest
@testable import Island

/// Themes: every version stays readable, Midnight dark is the island as it always was, and the choice is kept.
@MainActor
final class ThemeTests: XCTestCase {
    private var versions: [(name: String, variant: ThemeVariant)] {
        // Those left out of this version too, so ticking one back in can't bring a failure with it.
        (IslandTheme.builtIn + IslandTheme.all.filter { theme in !IslandTheme.builtIn.contains { $0.id == theme.id } }).flatMap { [("\($0.name), dark", $0.dark), ("\($0.name), light", $0.light)] }
    }

    func testEveryThemeHasALightAndADarkVersionAndAnIdOfItsOwn() {
        XCTAssertEqual(IslandTheme.all.map(\.id), IslandTheme.shippedIDs, "a listed theme has no code, file or picture")
        XCTAssertEqual(Set(IslandTheme.all.map(\.id)).count, IslandTheme.all.count)
        for theme in IslandTheme.all {
            XCTAssertTrue(theme.dark.isDark, theme.name)
            XCTAssertFalse(theme.light.isDark, theme.name)
            XCTAssertFalse(theme.dark.dusk.isEmpty || theme.light.dusk.isEmpty, "\(theme.name): the black needs a colour to melt into")
        }
        XCTAssertEqual(IslandTheme.named("no-such-theme").id, IslandTheme.midnight.id)
    }

    func testTextIconsAndStatusColoursReadOnEveryColourOfEveryTheme() {
        for (name, variant) in versions {
            let numbers = ThemePalette(variant).numbers
            for ground in variant.grounds {
                for strength in [numbers.primary, numbers.secondary, numbers.tertiary] {
                    XCTAssertGreaterThanOrEqual(variant.ink.over(ground, alpha: strength).contrast(with: ground), 4.5, "\(name): text at \(strength)")
                }
                XCTAssertGreaterThanOrEqual(variant.ink.over(ground, alpha: numbers.glyph).contrast(with: ground), 3, "\(name): icons")
                XCTAssertGreaterThanOrEqual(numbers.accent.contrast(with: ground), 4.5, "\(name): accent")
                for colour in numbers.status {
                    XCTAssertGreaterThanOrEqual(colour.contrast(with: ground), 4.5, "\(name): status colours")
                }
            }
            XCTAssertGreaterThanOrEqual(numbers.onAccent.contrast(with: numbers.accent), 4.5, "\(name): the label on an accent button")
            XCTAssertLessThanOrEqual(numbers.tertiary, numbers.secondary, name)
            XCTAssertLessThanOrEqual(numbers.secondary, numbers.primary, name)
        }
    }

    func testMidnightDarkIsTheIslandAsItWasBeforeThemes() {
        let variant = IslandTheme.midnight.dark
        XCTAssertTrue(variant.isPlainBlack, "nothing is drawn behind it and nothing moves")
        XCTAssertEqual(variant.ink, .white)
        let numbers = ThemePalette(variant).numbers
        // The strengths and colours the island had as constants.
        XCTAssertEqual([numbers.primary, numbers.secondary, numbers.tertiary, numbers.glyph], [0.96, 0.66, 0.52, 0.38])
        XCTAssertEqual(numbers.accent, RGB(red: 0.118, green: 0.843, blue: 0.376))
        XCTAssertEqual(numbers.status, [ThemePalette.warningBase, ThemePalette.dangerBase, ThemePalette.timerBase, ThemePalette.recordingBase])
        XCTAssertEqual(numbers.onAccent, RGB(0x101014))
        for theme in IslandTheme.all where theme.id != "midnight" {
            XCTAssertFalse(theme.dark.isPlainBlack || theme.light.isPlainBlack, theme.name)
        }
        XCTAssertFalse(IslandTheme.midnight.light.isPlainBlack)
    }

    func testContrastIsWCAGs() {
        XCTAssertEqual(RGB.white.contrast(with: .black), 21, accuracy: 0.01)
        XCTAssertEqual(RGB(0x777777).contrast(with: .white), 4.48, accuracy: 0.01)
        XCTAssertEqual(RGB.white.over(.black, alpha: 0.5), RGB(red: 0.5, green: 0.5, blue: 0.5))
        // Already readable: left alone. Not readable: moved towards the ink, and no further than it takes.
        XCTAssertEqual(ThemePalette.readable(RGB(0x1ED760), towards: .white, on: [.black]), RGB(0x1ED760))
        let moved = ThemePalette.readable(RGB(0xFFB84A), towards: .black, on: [.white])
        XCTAssertGreaterThanOrEqual(moved.contrast(with: .white), 4.5)
        XCTAssertLessThan(moved.contrast(with: .white), 5.5)
    }

    func testTheChoiceIsKeptAndSystemFollowsTheMac() throws {
        let other = try XCTUnwrap(IslandTheme.all.first { $0.id != "midnight" }, "needs a second theme shipped")
        let preferences = TestSupport.preferences(for: self)
        let store = ThemeStore(preferences: preferences, systemIsDark: false)
        var changes = 0
        store.onChange = { changes += 1 }
        XCTAssertEqual(store.theme.id, "midnight")
        XCTAssertEqual(store.mode, .dark, "black until the user says otherwise, as the island always was")
        XCTAssertEqual(store.meltHeight, 0, "a black panel needs no room to fade into")

        store.select(other)
        store.select(other)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(store.meltHeight, DesignTokens.meltHeight)
        XCTAssertTrue(store.isDark)

        store.setMode(.system)
        XCTAssertFalse(store.isDark, "the Mac is in Light Mode")
        store.systemIsDark = true
        XCTAssertTrue(store.isDark)
        XCTAssertEqual(changes, 3)
        store.systemIsDark = true
        XCTAssertEqual(changes, 3, "nothing changed")

        let reopened = ThemeStore(preferences: preferences, systemIsDark: false)
        XCTAssertEqual(reopened.theme.id, other.id)
        XCTAssertEqual(reopened.mode, .system)
        XCTAssertFalse(reopened.variant.isDark)

        store.setMode(.light)
        store.select(.midnight)
        XCTAssertEqual(store.meltHeight, DesignTokens.meltHeight, "Midnight's light version is not black")
        DesignTokens.theme.palette = ThemePalette(IslandTheme.midnight.dark)
    }

    func testAColouredThemeMakesRoomAboveTheContentAndABlackOneTakesItBack() throws {
        let environment = try TestSupport.environment(["--ui-testing", "--simulate-display=notched"], for: self)
        let black = environment.state.placement
        XCTAssertEqual(black.bodyTopInset, 0)

        environment.theme.select(TestSupport.theme("sunset"))
        let coloured = environment.state.placement
        XCTAssertEqual(coloured.bodyTopInset, DesignTokens.meltHeight)
        for tab in IslandTab.allCases {
            XCTAssertEqual(coloured.expanded(tab).height, black.expanded(tab).height + DesignTokens.meltHeight, "\(tab)")
            XCTAssertEqual(coloured.contentHeight(tab), black.contentHeight(tab), "\(tab): the content keeps its size")
            XCTAssertTrue(coloured.windowFrame.contains(coloured.expanded(tab)), "\(tab): the window is sized for it")
        }
        XCTAssertEqual(coloured.collapsed, black.collapsed, "closed, the island is the same black capsule in every theme")

        environment.theme.select(.midnight)
        XCTAssertEqual(environment.state.placement, black)
    }

    func testTheSameFrameIsDrawnTwiceTheSameWay() {
        // Stars, petals and the rest are placed from a seed, not at random.
        let first = ThemePainter.specks(seed: 7, count: 12)
        let second = ThemePainter.specks(seed: 7, count: 12)
        XCTAssertEqual(first.map(\.x), second.map(\.x))
        XCTAssertNotEqual(first.map(\.x), ThemePainter.specks(seed: 8, count: 12).map(\.x))
        XCTAssertTrue(first.allSatisfy { (0..<1).contains($0.x) && (0..<1).contains($0.y) })
    }

    func testAThemeSurvivesBeingWrittenToAFile() throws {
        let original = TestSupport.theme("aurora")
        let data = try JSONEncoder().encode(ThemeFile(original))
        let read = try JSONDecoder().decode(ThemeFile.self, from: data).theme(id: original.id) { _ in throw CocoaError(.fileNoSuchFile) }
        XCTAssertEqual(try JSONEncoder().encode(ThemeFile(read)).count, data.count)
        XCTAssertEqual(read.light.base, original.light.base)
        XCTAssertEqual(read.dark.art, original.dark.art)
    }

    func testAPictureFillsThePanelAndIsNotPlainBlack() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        var variant = IslandTheme.midnight.dark
        variant.image = ThemeImage(picture: try XCTUnwrap(context.makeImage()))
        XCTAssertFalse(variant.isPlainBlack)

        // Taller than the picture's shape, so it has to be cropped to reach every corner.
        let canvas = Canvas { context, size in
            ThemePainter(variant: variant, size: size, time: 0).draw(in: &context, meltHeight: 0)
        }.frame(width: 40, height: 40)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: canvas).cgImage))
        for point in [(1, 1), (38, 38)] {
            let colour = try XCTUnwrap(bitmap.colorAt(x: point.0, y: point.1)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(colour.redComponent, 0.7)
            XCTAssertLessThan(colour.blueComponent, 0.3)
        }

        // Anchored, the 2:1 picture is only 20 tall: the base shows above it.
        variant.image?.anchorsBottom = true
        let anchored = Canvas { [variant] context, size in
            ThemePainter(variant: variant, size: size, time: 0).draw(in: &context, meltHeight: 0)
        }.frame(width: 40, height: 40)
        let lower = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: anchored).cgImage))
        XCTAssertLessThan(try XCTUnwrap(lower.colorAt(x: 20, y: 5)?.usingColorSpace(.sRGB)).redComponent, 0.2)
        XCTAssertGreaterThan(try XCTUnwrap(lower.colorAt(x: 20, y: 38)?.usingColorSpace(.sRGB)).redComponent, 0.7)

        // Moved down by half its height, it starts at 30.
        variant.image?.offsetY = 0.5
        let shifted = Canvas { [variant] context, size in
            ThemePainter(variant: variant, size: size, time: 0).draw(in: &context, meltHeight: 0)
        }.frame(width: 40, height: 40)
        let moved = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: shifted).cgImage))
        XCTAssertLessThan(try XCTUnwrap(moved.colorAt(x: 20, y: 25)?.usingColorSpace(.sRGB)).redComponent, 0.2)
        XCTAssertGreaterThan(try XCTUnwrap(moved.colorAt(x: 20, y: 39)?.usingColorSpace(.sRGB)).redComponent, 0.7)
    }
}
