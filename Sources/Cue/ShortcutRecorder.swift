import AppKit
import Carbon.HIToolbox
import CueCore
import SwiftUI

struct ShortcutRecorder: NSViewRepresentable {
    let keys: KeySpec?
    let onRecord: (KeySpec) -> Void

    func makeNSView(context: Context) -> ShortcutButton {
        ShortcutButton()
    }

    func updateNSView(_ button: ShortcutButton, context: Context) {
        button.shortcut = keys
        button.onRecord = onRecord
    }
}

/// Route key equivalents before a command such as ⌘S can invoke another editor control.
final class ShortcutRecordingWindow: NSWindow {
    // A recorded press can outlive the recorder's focus and the draft view that captured it.
    private var capturedKeyCodes: Set<UInt16> = []

    private func consumeRecorderEvent(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyUp:
            return capturedKeyCodes.remove(event.keyCode) != nil
        case .keyDown:
            if event.isARepeat, capturedKeyCodes.contains(event.keyCode) { return true }
            if let button = firstResponder as? ShortcutButton, button.capture(event) {
                capturedKeyCodes.insert(event.keyCode)
                return true
            }
            // A fresh down starts a new press even if another window received the release.
            capturedKeyCodes.remove(event.keyCode)
            return false
        default:
            return false
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if consumeRecorderEvent(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if consumeRecorderEvent(event) { return }
        if let button = firstResponder as? ShortcutButton,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           !button.bounds.contains(button.convert(event.locationInWindow, from: nil)) {
            button.cancel()
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        (firstResponder as? ShortcutButton)?.cancel()
        super.resignKey()
    }
}

final class ShortcutButton: NSButton {
    var onRecord: ((KeySpec) -> Void)?
    var shortcut: KeySpec? {
        didSet {
            if oldValue != shortcut { cancel() }
        }
    }
    private(set) var recording = false

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggleRecording)
        toolTip = "Click to record a shortcut. Escape cancels."
        setAccessibilityLabel("Record a keyboard shortcut")
        cancel()
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    @objc private func toggleRecording() {
        if recording {
            cancel()
        } else if window?.makeFirstResponder(self) == true {
            recording = true
            title = "Press keys…"
            setAccessibilityValue(title)
        }
    }

    func cancel() {
        recording = false
        title = shortcut?.description ?? "Press to record"
        setAccessibilityValue(title)
    }

    override func resignFirstResponder() -> Bool {
        cancel()
        return super.resignFirstResponder()
    }

    func capture(_ event: NSEvent) -> Bool {
        guard recording else { return false }
        guard !event.isARepeat else { return true }
        switch Int(event.keyCode) {
        case kVK_Escape:
            cancel()
        case kVK_Tab:
            cancel()
            if event.modifierFlags.contains(.shift) {
                window?.selectPreviousKeyView(self)
            } else {
                window?.selectNextKeyView(self)
            }
        default:
            let modifiers = Modifiers(flags: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)))
            guard let keys = KeySpec(modifiers: modifiers, keyCode: event.keyCode) else {
                title = "Unsupported key · try again"
                setAccessibilityValue(title)
                return true
            }
            cancel()
            onRecord?(keys)
        }
        return true
    }
}
