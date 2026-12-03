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
