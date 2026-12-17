import AppKit
import Carbon.HIToolbox
import CoreGraphics
import XCTest
@testable import Island

@MainActor
final class ChordShortcutTests: XCTestCase {
    private let leftCommand = CGEventFlags.maskCommand.rawValue | 0x08
    private let leftOption = CGEventFlags.maskAlternate.rawValue | 0x20
    private let rightOption = CGEventFlags.maskAlternate.rawValue | 0x40
    private let fnFlag = CGEventFlags.maskSecondaryFn.rawValue
    private let command = UInt16(kVK_Command)
    private let option = UInt16(kVK_Option)

    func testDefaultRecordsWhileLeftCommandAndLeftOptionAreHeld() {
        var gesture = ChordGesture(shortcut: .voiceDefault)
        XCTAssertNil(gesture.read(.flagsChanged, code: command, flags: leftCommand))
        XCTAssertEqual(gesture.read(.flagsChanged, code: option, flags: leftCommand | leftOption), .pressed)
        XCTAssertEqual(gesture.read(.flagsChanged, code: option, flags: leftCommand), .released)
        XCTAssertNil(gesture.read(.flagsChanged, code: command, flags: 0))
    }

    func testTheRightOptionKeyIsADifferentKey() {
        var gesture = ChordGesture(shortcut: .voiceDefault)
        XCTAssertNil(gesture.read(.flagsChanged, code: command, flags: leftCommand))
        XCTAssertNil(gesture.read(.flagsChanged, code: UInt16(kVK_RightOption), flags: leftCommand | rightOption))
    }

    func testAnotherKeyCancelsAndNothingRestartsUntilEveryKeyIsUp() {
        var gesture = ChordGesture(shortcut: .voiceDefault)
        XCTAssertNil(gesture.read(.flagsChanged, code: command, flags: leftCommand))
        XCTAssertEqual(gesture.read(.flagsChanged, code: option, flags: leftCommand | leftOption), .pressed)
        XCTAssertEqual(gesture.read(.keyDown, code: UInt16(kVK_Escape), flags: leftCommand | leftOption), .cancelled)
        XCTAssertNil(gesture.read(.keyUp, code: UInt16(kVK_Escape), flags: leftCommand | leftOption), "⌘⌥Esc isn't a recording")
        XCTAssertNil(gesture.read(.flagsChanged, code: option, flags: leftCommand))
        XCTAssertNil(gesture.read(.flagsChanged, code: command, flags: 0))
        XCTAssertNil(gesture.read(.flagsChanged, code: command, flags: leftCommand))
        XCTAssertEqual(gesture.read(.flagsChanged, code: option, flags: leftCommand | leftOption), .pressed)
    }

    func testSeveralRegularKeysAndKeyRepeat() {
        let keys: [UInt16] = [UInt16(kVK_ANSI_A), UInt16(kVK_ANSI_S)]
        var gesture = ChordGesture(shortcut: GlobalShortcut(keys: [keys[0]: "A", keys[1]: "S"]))
        XCTAssertNil(gesture.read(.keyDown, code: keys[0], flags: 0))
        XCTAssertEqual(gesture.read(.keyDown, code: keys[1], flags: 0), .pressed)
        XCTAssertNil(gesture.read(.keyDown, code: keys[1], flags: 0, repeating: true))
        XCTAssertEqual(gesture.read(.keyUp, code: keys[0], flags: 0), .released)
    }

    func testFnAloneIgnoresTheFnBitThatArrowKeysCarry() {
        var gesture = ChordGesture(shortcut: .fnAlone)
        XCTAssertNil(gesture.read(.keyDown, code: UInt16(kVK_LeftArrow), flags: fnFlag))
        XCTAssertNil(gesture.read(.keyUp, code: UInt16(kVK_LeftArrow), flags: fnFlag))
        XCTAssertEqual(gesture.read(.flagsChanged, code: PhysicalKey.fn, flags: fnFlag), .pressed)
        XCTAssertEqual(gesture.read(.keyDown, code: UInt16(kVK_LeftArrow), flags: fnFlag), .cancelled)
    }

    func testAMissedKeyUpHealsAndALostTapReleases() {
        let a = UInt16(kVK_ANSI_A)
        var gesture = ChordGesture(shortcut: .fnAlone)
        var stuck = true
        gesture.isStillDown = { _ in stuck }
        XCTAssertNil(gesture.read(.keyDown, code: a, flags: 0))
        stuck = false  // its key-up never arrived
        XCTAssertNil(gesture.read(.keyDown, code: UInt16(kVK_ANSI_B), flags: 0))
        XCTAssertNil(gesture.read(.keyUp, code: UInt16(kVK_ANSI_B), flags: 0))
        XCTAssertEqual(gesture.read(.flagsChanged, code: PhysicalKey.fn, flags: fnFlag), .pressed)
        XCTAssertEqual(gesture.reset(), .released)
    }

    func testEarlierSavedShortcutsStillLoad() throws {
        let commandGrave = #"{"keyCode":50,"modifiers":256,"title":"⌘`"}"#
        let loaded = try JSONDecoder().decode(GlobalShortcut.self, from: Data(commandGrave.utf8))
        XCTAssertEqual(loaded.keys, [UInt16(kVK_ANSI_Grave), command].sorted())
        XCTAssertNotNil(loaded.hotKey)
        let oldFn = "{\"keyCode\":63,\"modifiers\":\(kEventKeyModifierFnMask),\"title\":\"Fn/Globe\"}"
        let fn = try JSONDecoder().decode(GlobalShortcut.self, from: Data(oldFn.utf8))
        XCTAssertEqual(fn.keys, [PhysicalKey.fn])

        let preferences = TestSupport.preferences(for: self)
        let tooMany = GlobalShortcut(keys: [command: "", option: "", 0: "A", 1: "S"])
        XCTAssertFalse(tooMany.isSupported)
        preferences.voiceShortcut = tooMany
        XCTAssertEqual(preferences.voiceShortcut, .voiceDefault)
    }

    func testPermissionIsExplicitAndDenialLeavesTheOldShortcutWorking() {
        let registrar = FakeGlobalShortcut()
        let prefs = TestSupport.preferences(for: self)
        let settings = VoiceShortcutSettings(preferences: prefs, registrar: registrar)
        let commandGrave = GlobalShortcut(keys: [command: "", UInt16(kVK_ANSI_Grave): "`"])
        settings.setShortcut(commandGrave)
        settings.setEnabled(true)
        XCTAssertEqual(registrar.registered, commandGrave, "a system hot key needs no permission")
        XCTAssertEqual(registrar.inputMonitoringRequests, 0)

        settings.captureChanged(true)
        settings.setShortcut(.fnAlone)
        settings.captureChanged(false)
        XCTAssertEqual(settings.pendingInputMonitoringShortcut, .fnAlone)
        XCTAssertEqual(registrar.inputMonitoringRequests, 0, "choosing a chord doesn't prompt on its own")
        settings.requestInputMonitoring()
        XCTAssertEqual(registrar.inputMonitoringRequests, 1)
        XCTAssertEqual(registrar.registered, commandGrave)
        XCTAssertEqual(prefs.voiceShortcut, commandGrave)

        registrar.grantsInputMonitoringOnRequest = true
        settings.requestInputMonitoring()
        XCTAssertNil(settings.pendingInputMonitoringShortcut)
        XCTAssertEqual(registrar.registered, .fnAlone)
        XCTAssertEqual(prefs.voiceShortcut, .fnAlone)
        settings.setEnabled(false)
        XCTAssertNil(registrar.registered, "disabling immediately stops listening")
    }

    func testTheDefaultAsksForPermissionOnlyFromTheButton() {
        let registrar = FakeGlobalShortcut()
        let prefs = TestSupport.preferences(for: self)
        let settings = VoiceShortcutSettings(preferences: prefs, registrar: registrar)
        settings.setEnabled(true)
        XCTAssertEqual(settings.pendingInputMonitoringShortcut, .voiceDefault)
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(registrar.inputMonitoringRequests, 0)
        registrar.grantsInputMonitoringOnRequest = true
        settings.requestInputMonitoring()
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(registrar.registered, .voiceDefault)
    }

    func testRelaunchWithPermissionRevokedDoesNotRequestIt() {
        let registrar = FakeGlobalShortcut()
        let prefs = TestSupport.preferences(for: self)
        prefs.voiceShortcut = .fnAlone
        prefs.voiceShortcutEnabled = true
        let settings = VoiceShortcutSettings(preferences: prefs, registrar: registrar)
        settings.start()
        XCTAssertEqual(settings.pendingInputMonitoringShortcut, .fnAlone)
        XCTAssertNil(registrar.registered)
        XCTAssertEqual(registrar.inputMonitoringRequests, 0)
    }
}
