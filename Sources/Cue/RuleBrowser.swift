import CueCore
import Foundation
import Observation

enum RuleActionKind {
    case keys, shell
}

/// A missing action means the recorder is waiting for its first shortcut.
struct RuleDraft: Equatable {
    var trigger: Trigger
    var action: Action?
    var name: String?

    static func == (lhs: RuleDraft, rhs: RuleDraft) -> Bool {
        lhs.trigger == rhs.trigger && lhs.action == rhs.action && Rule.sameName(lhs.name, rhs.name)
    }

    init(trigger: Trigger, action: Action? = nil) {
        self.trigger = trigger
        self.action = action
    }

    init(_ rule: Rule) {
        self.init(trigger: rule.trigger, action: rule.action)
        name = rule.name
    }

    var kind: RuleActionKind {
        if case .shell = action { return .shell }
        return .keys
    }

    var rule: Rule? {
        guard let action else { return nil }
        if case .shell(let command) = action, command.allSatisfy(\.isWhitespace) { return nil }
        return Rule(trigger: trigger, action: action, name: name)
    }
}

enum AutomationSelection: Hashable {
    case saved(Trigger)
    case draft
}

/// A draft holds the exact rules it started from. Watcher updates continue to describe the live file.
@MainActor @Observable
final class RuleBrowser {
    private let url: URL
    private(set) var config = ConfigState()
    private var original: Config?
    private var draft: RuleDraft?
    private(set) var isCreating = false
    var isRenaming = false
    private(set) var saveError: String?
    private var alternateAction: Action?
    var selection: Trigger? {
        didSet {
            if oldValue != selection {
                alternateAction = nil
                isRenaming = false
            }
        }
    }

    enum EmptyState: String {
        case welcome = "Create your first automation"
        case empty = "No automations"
    }

    private(set) var emptyState: EmptyState

    init(url: URL = ConfigFile.defaultURL, emptyState: EmptyState = .empty) {
        self.url = url
        self.emptyState = emptyState
    }

    var accessibilityAllowed = false
    var showsAccessNotice: Bool { !accessibilityAllowed && !isDirty && !config.rules.isEmpty }

    var listedRules: [Rule] { original?.rules ?? config.rules }
    // A new draft may have the same trigger as a saved row. Keep the saved selection for Cancel.
    var sidebarSelection: AutomationSelection? {
        get { isCreating ? .draft : selection.map(AutomationSelection.saved) }
        set {
            guard !isDirty, case .saved(let trigger) = newValue,
                  listedRules.contains(where: { $0.trigger == trigger }) else { return }
            selection = trigger
        }
    }

    var isDirty: Bool { draft != nil }
    var hasExternalChanges: Bool { original.map { $0.rules != config.rules } ?? false }

    var originalRule: Rule? {
        isCreating ? nil : listedRules.first { $0.trigger == selection }
    }
    var selectedDraft: RuleDraft? { draft ?? originalRule.map(RuleDraft.init) }
    var selectedRule: Rule? { selectedDraft?.rule }

    var candidate: Config? {
        var rules = listedRules
        if let draft {
            guard let draft = draft.rule else { return nil }
            if isCreating {
                rules.append(draft)
            } else if let index = rules.firstIndex(where: { $0.trigger == selection }) {
                rules[index] = draft
            }
        }
        return Config(rules: rules)
    }

    func update(_ config: ConfigState) {
        let previousAction = selectedDraft?.action
        self.config = config
        if !config.rules.isEmpty || config.error != nil { emptyState = .empty }
        if !isDirty && originalRule == nil {
            selection = config.rules.first?.trigger
        }
        if previousAction != selectedDraft?.action { alternateAction = nil }
    }

    /// Prefer a single modifier, then none, before offering combinations.
    private static let modifierChoices: [Modifiers] = {
        let singles: [Modifiers] = [.control, .option, .shift, .command]
        var combinations: [Modifiers] = [[]]
        for modifier in singles {
            combinations += combinations.map { $0.union(modifier) }
        }
        return singles + combinations.filter { !singles.contains($0) }
    }()

    var availableTrigger: Trigger? {
        let used = Set(config.rules.map(\.trigger))
        for modifiers in Self.modifierChoices {
            for edge in [Edge.right, .left, .top, .bottom] {
                let trigger = Trigger(edge: edge, modifiers: modifiers)
                if !used.contains(trigger) { return trigger }
            }
        }
        return nil
    }

    func rename(_ trigger: Trigger) {
        sidebarSelection = .saved(trigger)
        guard sidebarSelection == .saved(trigger) else { return }
        isRenaming = true
    }

    func setName(_ text: String) {
        edit { $0.name = text.isEmpty ? nil : text }
    }

    func newRule() {
        guard !isDirty, config.error == nil, let trigger = availableTrigger else { return }
        original = Config(rules: config.rules)
        alternateAction = nil
        isCreating = true
        isRenaming = false
        draft = RuleDraft(trigger: trigger)
        saveError = nil
    }

    func useTerminalExample() {
        guard !isDirty, config.rules.isEmpty, config.error == nil else { return }
        newRule()
        edit {
            $0.trigger = Trigger(edge: .right, modifiers: .control)
            $0.name = "Open Terminal"
            $0.action = .shell("open -a Terminal")
        }
    }

    func edit(_ change: (inout RuleDraft) -> Void) {
        guard var rule = selectedDraft else { return }
        change(&rule)
        saveError = nil
        if rule == originalRule.map(RuleDraft.init) {
            resetDraft()
        } else {
            original = original ?? Config(rules: config.rules)
            draft = rule
        }
    }

    func setModifier(_ modifier: Modifiers, enabled: Bool) {
        edit { rule in
            if enabled {
                rule.trigger.modifiers.insert(modifier)
            } else {
                rule.trigger.modifiers.remove(modifier)
            }
        }
    }

    /// Keep the value of the other control while switching within this rule.
    func selectActionKind(_ kind: RuleActionKind) {
        guard let current = selectedDraft, current.kind != kind else { return }
        let next = alternateAction ?? (kind == .shell ? .shell("") : nil)
        let owner = selection
        edit { $0.action = next }
        // Returning to the original action can discard the draft and select a surviving rule.
        if selection == owner && selectedDraft?.action == next { alternateAction = current.action }
    }

    func discard() {
        isRenaming = false
        resetDraft()
    }

    private func resetDraft() {
        isCreating = false
        alternateAction = nil
        draft = nil
        original = nil
        saveError = nil
        update(config)
    }

    // A trigger is unique within a valid file. Never infer the identity of a removed rule from its index.
    private var rebasedRule: RuleDraft? {
        guard let draft, let originalRule,
              let live = config.rules.first(where: { $0.trigger == originalRule.trigger }) else { return nil }
        var latest = RuleDraft(live)
        if draft.action != originalRule.action {
            guard latest.action == originalRule.action || latest.action == draft.action else { return nil }
            latest.action = draft.action
        }
        if !Rule.sameName(draft.name, originalRule.name) {
            guard Rule.sameName(latest.name, originalRule.name) || Rule.sameName(latest.name, draft.name) else {
                return nil
            }
            latest.name = draft.name
        }
        latest.trigger = draft.trigger
        return latest
    }

    var canReapply: Bool { config.error == nil && (isCreating || rebasedRule != nil) }

    func reapply() {
        guard hasExternalChanges, canReapply else { return }
        if isCreating {
            original = Config(rules: config.rules)
            saveError = nil
            return
        }
        guard let rule = rebasedRule else { return }
        discard()
        edit { $0 = rule }
    }

    func save() {
        guard let original, let draft else { return }
        guard let candidate else {
            saveError = draft.kind == .keys ? "Record a shortcut before saving." : "The command can’t be blank."
            return
        }
        do {
            try ConfigFile.save(candidate, replacing: original, at: url)
            config.apply(.success(candidate))
            selection = draft.trigger
            discard()
        } catch {
            config.apply(ConfigFile.read(from: url))
            // The live conflict and read-error labels already track recovery on later reloads.
            saveError = nil
            if !(error is ConfigFile.SaveConflict), config.error == nil {
                saveError = (error as? ConfigError)?.description ?? error.localizedDescription
            }
        }
    }
}
