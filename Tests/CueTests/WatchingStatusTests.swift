@testable import Cue
import CueCore
import Testing

@MainActor
@Test func watchingStatusCountsOnlyLiveAutomations() {
    let first = Rule(trigger: Trigger(edge: .right, modifiers: .control), action: .shell("first"))
    var second = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .shell("second"), enabled: false)
    let watcher = EdgeWatcher(rules: [], environment: .init(
        layout: { DisplayLayout(frames: []) }, currentInput: { (.zero, []) }), fire: { _ in })
    func status(_ rules: [Rule], paused: Bool = false, trusted: Bool = true, running: Bool = true) -> WatchingStatus {
        watcher.isPaused = paused
        watcher.setRules(rules)
        return WatchingStatus(saved: rules.count, enabled: watcher.enabledCount, paused: watcher.isPaused,
                              trusted: trusted, running: running)
    }

    #expect(WatchingStatus(saved: 0, enabled: 0, paused: false, trusted: false, running: false, welcome: true) == .welcome)
    #expect(status([], trusted: false, running: false) == .empty)
    #expect(status([second], trusted: false, running: false) == .allOff)
    #expect(status([first, second], trusted: false) == .needsAccess)
    #expect(status([first, second], running: false) == .failed)
    #expect(status([first, second], paused: true, trusted: false, running: false) == .paused)
    #expect(status([], paused: true) == .paused)
    #expect(status([first, second]) == .watching(1))
    #expect(status([first, second]).summary(saved: 2) == "1 active · 2 saved")
    #expect(status([first, second], paused: true).summary(saved: 2) == "0 active · 2 saved")
    second.enabled = true
    #expect(status([first, second]) == .watching(2))
}
