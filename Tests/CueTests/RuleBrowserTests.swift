@testable import Cue
import CueCore
import Testing

@MainActor
@Test func selectionFollowsTheTriggerThroughReloads() {
    let browser = RuleBrowser()
    let right = Rule(trigger: Trigger(edge: .right, modifiers: .control), action: .shell("first"))
    var left = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .shell("second"))
    var config = ConfigState()
    browser.update(config)
    #expect(browser.selectedRule == nil)

    config.apply(.success(Config(rules: [right, left])))
    browser.update(config)
    #expect(browser.selectedRule == right)
    browser.selection = left.trigger
    left.action = .shell("updated")
    config.apply(.success(Config(rules: [left, right])))
    browser.update(config)
    #expect(browser.selectedRule == left)

    let error = ConfigError("invalid JSON")
    config.apply(.failure(error))
    browser.update(config)
    #expect(browser.selectedRule == left)
    #expect(browser.config.error == error)

    config.apply(.success(Config(rules: [right])))
    browser.update(config)
    #expect(browser.selectedRule == right)
    config.apply(.success(Config(rules: [])))
    browser.update(config)
    #expect(browser.selection == nil)
}
