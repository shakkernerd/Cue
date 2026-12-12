import AppKit
import Carbon.HIToolbox
@testable import Cue
import CueCore
import Testing

@MainActor
@Test func focusedRecordingConsumesPhysicalKeysAndCancelsWithoutEditing() throws {
    _ = NSApplication.shared
    let window = ShortcutRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
                                         styleMask: .titled, backing: .buffered, defer: true)
    let button = ShortcutButton()
    window.contentView?.addSubview(button)
    let original = try KeySpec.parse("cmd+r")
    button.shortcut = original
    var captured: [KeySpec] = []
    button.onRecord = { captured.append($0) }

    func key(_ code: Int, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: "x",
                         charactersIgnoringModifiers: "x", isARepeat: false, keyCode: UInt16(code))!
    }

    button.performClick(nil)
    #expect(window.firstResponder === button)
    window.sendEvent(key(kVK_ANSI_Keypad4))
    #expect(button.recording)
    #expect(button.shortcut == original)
    window.sendEvent(key(kVK_Escape))
    #expect(!button.recording)
    #expect(button.title == original.description)

    button.performClick(nil)
    window.makeFirstResponder(nil)
    #expect(!button.recording)
    button.performClick(nil)
    window.resignKey()
    #expect(!button.recording)
    button.performClick(nil)
    window.sendEvent(key(kVK_Tab))
    #expect(!button.recording)
    #expect(captured.isEmpty)

    button.performClick(nil)
    window.sendEvent(key(kVK_ANSI_4, flags: [.control, .shift, .capsLock]))
    #expect(captured == [try KeySpec.parse("ctrl+shift+4")])
    #expect(!button.recording)

    button.performClick(nil)
    #expect(window.performKeyEquivalent(with: key(kVK_ANSI_S, flags: .command)))
    #expect(captured.last == (try KeySpec.parse("cmd+s")))
    #expect(!button.recording)
}

@MainActor
@Test func heldShortcutIsConsumedAcrossFocusChangesUntilReleased() throws {
    _ = NSApplication.shared
    let window = ShortcutRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180),
                                         styleMask: .titled, backing: .buffered, defer: true)
    let button = ShortcutButton()
    #expect(button.title == "Press to record")
    let nextResponder = KeyDownCounter()
    window.contentView?.addSubview(button)
    window.contentView?.addSubview(nextResponder)

    func commandS(_ type: NSEvent.EventType = .keyDown, repeating: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: .command, timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, characters: "s",
                                      charactersIgnoringModifiers: "s", isARepeat: repeating,
                                      keyCode: UInt16(kVK_ANSI_S)))
    }

    button.performClick(nil)
    #expect(window.performKeyEquivalent(with: try commandS()))
    #expect(!button.recording)
    #expect(window.makeFirstResponder(nextResponder))
    window.resignKey()
    #expect(window.performKeyEquivalent(with: try commandS(repeating: true)))
    window.sendEvent(try commandS(repeating: true))
    #expect(nextResponder.keyDownCount == 0)

    window.sendEvent(try commandS(.keyUp))
    #expect(!window.performKeyEquivalent(with: try commandS()))
    window.sendEvent(try commandS())
    #expect(nextResponder.keyDownCount == 1)

    // A release can be delivered elsewhere while the editor is inactive.
    button.performClick(nil)
    window.sendEvent(try commandS())
    #expect(!button.recording)
    #expect(window.makeFirstResponder(nextResponder))
    #expect(!window.performKeyEquivalent(with: try commandS()))
    window.sendEvent(try commandS(repeating: true))
    #expect(nextResponder.keyDownCount == 2)
}

private final class KeyDownCounter: NSView {
    private(set) var keyDownCount = 0
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { keyDownCount += 1 }
}
