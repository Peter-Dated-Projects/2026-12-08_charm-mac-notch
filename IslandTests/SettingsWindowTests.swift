import AppKit
import XCTest
@testable import Island

/// The settings window answers the standard shortcuts itself. Its window is never put on screen.
@MainActor
final class SettingsWindowTests: XCTestCase {
    private func key(_ characters: String, _ flags: NSEvent.ModifierFlags = .command, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)!
    }

    func testCommandWClosesAndReturnsToTheMenuBar() {
        let controller = SettingsWindowController()
        let window = controller.makeWindow()
        NSApp.setActivationPolicy(.regular)
        XCTAssertTrue(window.performKeyEquivalent(with: key("w", in: window)))
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    func testCommandVPastesIntoTheFocusedField() {
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.titled], backing: .buffered, defer: true)
        let field = NSTextView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(field)
        window.makeFirstResponder(field)
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer { pasteboard.clearContents(); if let saved { pasteboard.setString(saved, forType: .string) } }
        pasteboard.clearContents()
        pasteboard.setString("sk-test", forType: .string)
        XCTAssertTrue(window.performKeyEquivalent(with: key("v", in: window)))
        XCTAssertEqual(field.string, "sk-test")
    }

    func testOtherKeysAreLeftAlone() {
        let window = SettingsWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        XCTAssertFalse(window.performKeyEquivalent(with: key("k", in: window)))
    }
}
