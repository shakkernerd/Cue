/// The live watcher and last valid rules determine status, even while the editor shows a draft.
enum WatchingStatus: Equatable {
    case welcome, empty, allOff, paused, needsAccess, failed
    case watching(Int)

    init(saved: Int, enabled: Int, paused: Bool, trusted: Bool, running: Bool, welcome: Bool = false) {
        self = if paused { .paused }
        else if saved == 0 { welcome ? .welcome : .empty }
        else if enabled == 0 { .allOff }
        else if !trusted { .needsAccess }
        else if !running { .failed }
        else { .watching(enabled) }
    }

    var title: String {
        switch self {
        case .welcome: "Getting started"
        case .empty: "No automations"
        case .allOff: "All off"
        case .paused: "Paused"
        case .needsAccess: "Needs access"
        case .failed: "Watching failed"
        case .watching(let count): "Watching · \(count)"
        }
    }

    var heading: String {
        switch self {
        case .watching: "Cue is watching"
        case .paused: "Cue is paused"
        default: title
        }
    }

    func summary(saved: Int) -> String {
        let active = if case .watching(let count) = self { count } else { 0 }
        return "\(active) active · \(saved) saved"
    }

    var symbol: String {
        switch self {
        case .watching: "cursorarrow.rays"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle"
        default: "cursorarrow.slash"
        }
    }
}
