import CoreGraphics
import CueCore
import Observation

/// One illustrated arrival. The engine sees only this draft and a synthetic display.
@MainActor @Observable
final class GestureSimulation {
    enum Phase {
        case idle, starting, pushing, dwelling, matched, missed, cancelled

        var isRunning: Bool { self == .starting || self == .pushing || self == .dwelling }
        var atEdge: Bool { self == .pushing || self == .dwelling || self == .matched || self == .missed }
    }

    static let travelTime = 0.38
    private(set) var phase: Phase = .idle
    @ObservationIgnored private var task: Task<Void, Never>?

    @discardableResult
    func start(_ rule: Rule) -> Task<Void, Never> {
        stop()
        phase = .starting
        let task = Task {
            do {
                // Show the centered cursor for a frame before starting, including on replay.
                try await Task.sleep(for: .milliseconds(70))
                try Task.checkCancellation()
                phase = .pushing
                try await Task.sleep(for: .seconds(Self.travelTime))

                try Task.checkCancellation()
                let layout = DisplayLayout(frames: [CGRect(x: 0, y: 0, width: 101, height: 101)])
                let center = CGPoint(x: 50, y: 50)
                let edge = rule.trigger.edge
                let point = CGPoint(x: edge == .left ? 0 : edge == .right ? 100 : center.x,
                                    y: edge == .top ? 0 : edge == .bottom ? 100 : center.y)
                let delta = CGVector(dx: point.x - center.x, dy: point.y - center.y)
                var engine = EdgeTriggerEngine(rules: [rule])
                engine.pointerMoved(to: point, delta: delta, modifiers: rule.trigger.modifiers, layout: layout, time: 0)
                guard let pending = engine.pending else { phase = .missed; return }
                phase = .dwelling
                try await Task.sleep(for: .seconds(pending.deadline))
                try Task.checkCancellation()
                let match = engine.deadlineReached(location: point, modifiers: rule.trigger.modifiers,
                                                   layout: layout, time: pending.deadline)
                phase = match == rule ? .matched : .missed
            } catch {
                // stop() already set the status for the cancelled run.
            }
        }
        self.task = task
        return task
    }

    func stop(showCancellation: Bool = false) {
        task?.cancel()
        task = nil
        phase = showCancellation ? .cancelled : .idle
    }
}
