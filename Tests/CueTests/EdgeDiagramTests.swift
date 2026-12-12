@testable import Cue
import CueCore
import enum SwiftUI.MoveCommandDirection
import Testing

@MainActor
@Test func arrowKeysEditOnlyTheDraftEdge() throws {
    let browser = RuleBrowser()
    let rule = Rule(trigger: Trigger(edge: .right, modifiers: [.option, .command]), action: .shell("echo test"))
    var config = ConfigState()
    config.apply(.success(Config(rules: [rule])))
    browser.update(config)

    let moves: [(MoveCommandDirection, Edge)] = [(.left, .left), (.up, .top), (.down, .bottom), (.right, .right)]
    for (direction, edge) in moves {
        let trigger = try #require(browser.selectedRule?.trigger)
        let controls = TriggerControls(browser: browser, trigger: trigger, phase: .idle)
        controls.selectEdge(try #require(Edge(direction)))

        var expected = rule
        expected.trigger.edge = edge
        #expect(browser.selectedRule == expected)
        #expect(browser.config.rules == [rule])
        #expect(browser.isDirty == (edge != rule.trigger.edge))
    }
}
