@testable import Cue
import CueCore
import Foundation
import Testing

@MainActor
@Test(arguments: Edge.allCases)
func gesturePreviewMatchesEachEdgeAndAction(_ edge: Edge) async throws {
    let preview = GestureSimulation()
    for action in [Action.keys(try .parse("f20")), .shell("exit 1")] {
        let rule = Rule(trigger: Trigger(edge: edge, modifiers: [.control, .shift]), action: action)
        let run = preview.start(rule)
        #expect(preview.phase.isRunning)
        await run.value
        #expect(preview.phase == .matched)
    }
}

@MainActor
@Test func cancelledPreviewCannotCompleteOrOverwriteItsReplacement() async {
    let preview = GestureSimulation()
    let rule = Rule(trigger: Trigger(edge: .top, modifiers: []), action: .shell("exit 1"))
    let first = preview.start(rule)
    preview.stop(showCancellation: true)
    await first.value
    #expect(preview.phase == .cancelled)
    let second = preview.start(rule)
    let replacement = preview.start(rule)
    await second.value
    #expect(preview.phase.isRunning)
    preview.stop()
    await replacement.value
    #expect(preview.phase == .idle)
}

@MainActor
@Test func cancellingAnExpiredDwellBeforeItsMainActorUpdateKeepsTheCancelledStatus() async throws {
    let preview = GestureSimulation()
    let rule = Rule(trigger: Trigger(edge: .bottom, modifiers: []), action: .shell("exit 1"))
    let run = preview.start(rule)
    while preview.phase == .starting || preview.phase == .pushing {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(preview.phase == .dwelling)
    // The delay expires while the main actor is still processing the cancel interaction.
    holdMainActorPastDwell()
    preview.stop(showCancellation: true)
    await run.value
    #expect(preview.phase == .cancelled)
}

@MainActor
private func holdMainActorPastDwell() {
    Thread.sleep(forTimeInterval: EdgeTriggerEngine.defaultDwell + 0.05)
}
