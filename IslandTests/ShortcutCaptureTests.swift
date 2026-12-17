import AppKit
import Carbon.HIToolbox
import CoreGraphics
import XCTest
@testable import Island

final class ShortcutCaptureTests: XCTestCase {
    private let none: UInt64 = 0
    // Raw flags as AppKit and Quartz report them: the generic bit plus the per-side device bit.
    private let leftCommand = CGEventFlags.maskCommand.rawValue | 0x08
    private let rightCommand = CGEventFlags.maskCommand.rawValue | 0x10
    private let leftOption = CGEventFlags.maskAlternate.rawValue | 0x20
    private let leftShift = CGEventFlags.maskShift.rawValue | 0x02
    private let fn = CGEventFlags.maskSecondaryFn.rawValue

    private func code(_ key: Int) -> UInt16 { UInt16(key) }

    func testSavesOnlyOnceEveryKeyIsUp() {
        var capture = ShortcutCapture()
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Option)), flags: leftOption))
        XCTAssertNil(capture.read(.down(code(kVK_ANSI_A), "a"), flags: leftOption))
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Shift)), flags: leftOption | leftShift))
        XCTAssertNil(capture.read(.up(code(kVK_ANSI_A)), flags: leftOption | leftShift))
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Option)), flags: leftShift))
        let saved = capture.read(.modifiersChanged(code(kVK_Shift)), flags: none)
        XCTAssertEqual(saved, .shortcut(GlobalShortcut(keys: [code(kVK_Option): "", code(kVK_Shift): "", code(kVK_ANSI_A): "A"])))
        guard case .shortcut(let shortcut) = saved else { return }
        XCTAssertEqual(shortcut.title, "⌥⇧A", "one key with modifiers is a system hot key, either side")
        XCTAssertNotNil(shortcut.hotKey)
    }

    func testModifiersOnlyKeepTheirSide() {
        var capture = ShortcutCapture()
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Command)), flags: leftCommand))
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Option)), flags: leftCommand | leftOption))
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Option)), flags: leftCommand))
        let saved = capture.read(.modifiersChanged(code(kVK_Command)), flags: none)
        XCTAssertEqual(saved, .shortcut(.voiceDefault))
        XCTAssertEqual(GlobalShortcut.voiceDefault.title, "Left ⌥ + Left ⌘")
        XCTAssertNil(GlobalShortcut.voiceDefault.hotKey, "modifier-only chords need the listener")

        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_RightCommand)), flags: rightCommand))
        guard case .shortcut(let right) = capture.read(.modifiersChanged(code(kVK_RightCommand)), flags: none) else {
            return XCTFail("a single modifier is allowed")
        }
        XCTAssertEqual(right.keys, [code(kVK_RightCommand)])
        XCTAssertEqual(right.title, "Right ⌘")
    }

    func testSeveralRegularKeysAndFnCombinationsAreAllowed() {
        var capture = ShortcutCapture()
        for key in [kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D] { XCTAssertNil(capture.read(.down(code(key), nil), flags: none)) }
        XCTAssertNil(capture.read(.up(code(kVK_ANSI_A)), flags: none))
        XCTAssertNil(capture.read(.up(code(kVK_ANSI_S)), flags: none))
        guard case .shortcut(let asd) = capture.read(.up(code(kVK_ANSI_D)), flags: none) else { return XCTFail("three keys") }
        XCTAssertEqual(asd.keys.count, 3)
        XCTAssertNil(asd.hotKey)

        XCTAssertNil(capture.read(.modifiersChanged(PhysicalKey.fn), flags: fn))
        XCTAssertNil(capture.read(.down(code(kVK_Space), " "), flags: fn))
        XCTAssertNil(capture.read(.modifiersChanged(PhysicalKey.fn), flags: none))
        guard case .shortcut(let fnSpace) = capture.read(.up(code(kVK_Space)), flags: none) else { return XCTFail("Fn + Space") }
        XCTAssertEqual(fnSpace.title, "Fn + Space")

        XCTAssertNil(capture.read(.modifiersChanged(PhysicalKey.fn), flags: fn))
        XCTAssertEqual(capture.read(.modifiersChanged(PhysicalKey.fn), flags: none), .shortcut(.fnAlone))
    }

    func testMoreThanThreeKeysAndCapsLockAreRejected() {
        var capture = ShortcutCapture()
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Command)), flags: leftCommand))
        for key in [kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D] { XCTAssertNil(capture.read(.down(code(key), nil), flags: leftCommand)) }
        for key in [kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_D] { XCTAssertNil(capture.read(.up(code(key)), flags: leftCommand)) }
        guard case .rejected = capture.read(.modifiersChanged(code(kVK_Command)), flags: none) else { return XCTFail("four keys") }

        guard case .rejected = capture.read(.modifiersChanged(PhysicalKey.capsLock), flags: CGEventFlags.maskAlphaShift.rawValue) else {
            return XCTFail("Caps Lock toggles instead of being held")
        }
    }

    func testFnReachingAFunctionKeyBindsTheFunctionKey() {
        var capture = ShortcutCapture()
        XCTAssertNil(capture.read(.modifiersChanged(PhysicalKey.fn), flags: fn))
        XCTAssertNil(capture.read(.down(code(kVK_F5), nil), flags: fn))
        XCTAssertNil(capture.read(.up(code(kVK_F5)), flags: fn))
        XCTAssertEqual(capture.read(.modifiersChanged(PhysicalKey.fn), flags: none),
                       .shortcut(GlobalShortcut(keys: [code(kVK_F5): "F5"])))
    }

    func testKeyRepeatDoesNotExtendTheChord() {
        var capture = ShortcutCapture()
        let key = code(kVK_ANSI_V)
        XCTAssertNil(capture.read(.down(key, "v"), flags: none))
        XCTAssertNil(capture.read(.down(key, "v", repeating: true), flags: none))
        XCTAssertEqual(capture.read(.up(key), flags: none), .shortcut(GlobalShortcut(keys: [key: "V"])))
    }

    func testEscapeAloneCancelsButModifiedEscapeCanBeRecorded() {
        var capture = ShortcutCapture()
        let escape = code(kVK_Escape)
        XCTAssertNil(capture.read(.down(escape, nil), flags: none))
        XCTAssertEqual(capture.read(.up(escape), flags: none), .cancelled)
        XCTAssertNil(capture.read(.modifiersChanged(code(kVK_Shift)), flags: leftShift))
        XCTAssertNil(capture.read(.down(escape, nil), flags: leftShift))
        XCTAssertNil(capture.read(.up(escape), flags: leftShift))
        XCTAssertEqual(capture.read(.modifiersChanged(code(kVK_Shift)), flags: none),
                       .shortcut(GlobalShortcut(keys: [code(kVK_Shift): "", escape: "Esc"])))
    }
}
