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
    var enabled = true

    static func == (lhs: RuleDraft, rhs: RuleDraft) -> Bool {
        lhs.trigger == rhs.trigger && lhs.action == rhs.action && lhs.enabled == rhs.enabled
            && Rule.sameName(lhs.name, rhs.name)
    }

    init(trigger: Trigger, action: Action? = nil) {
        self.trigger = trigger
        self.action = action
    }

    init(_ rule: Rule) {
        self.init(trigger: rule.trigger, action: rule.action)
        name = rule.name
        enabled = rule.enabled
    }

    var kind: RuleActionKind {
        if case .shell = action { return .shell }
        return .keys
    }

    var rule: Rule? {
        guard let action else { return nil }
        if case .shell(let command) = action, command.allSatisfy(\.isWhitespace) { return nil }
        return Rule(trigger: trigger, action: action, name: name, enabled: enabled)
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
    var onConfigResult: ((Result<Config, ConfigError>) -> Void)?
    private(set) var config = ConfigState()
    private var original: Config?
    private var draft: RuleDraft?
    private(set) var isCreating = false
    var isRenaming = false
    private(set) var saveError: String?
    var deletionTarget: Rule?
    private var alternateAction: Action?

    enum Destination: Equatable {
        case saved(Trigger, rename: Bool = false), new, quit
    }

    enum DraftDecision { case save, discard, keepEditing }

    var showsJSON = false
    private(set) var pendingNavigation: Destination?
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

    var watchingStatus = WatchingStatus.empty
    var showsAccessNotice: Bool { watchingStatus == .needsAccess && !isDirty }

    var listedRules: [Rule] { original?.rules ?? config.rules }
    // A new draft may have the same trigger as a saved row. Keep the saved selection for Cancel.
    var sidebarSelection: AutomationSelection? {
        get { isCreating ? .draft : selection.map(AutomationSelection.saved) }
        set {
            if case .saved(let trigger) = newValue { navigate(.saved(trigger)) }
        }
    }

    var isDirty: Bool { draft != nil }
    var hasExternalChanges: Bool { original.map { $0.rules != config.rules } ?? false }

    var originalRule: Rule? {
        isCreating ? nil : listedRules.first { $0.trigger == selection }
    }
    var selectedDraft: RuleDraft? { draft ?? originalRule.map(RuleDraft.init) }
    var selectedRule: Rule? { selectedDraft?.rule }

    // The sidebar keeps the draft’s snapshot, but the current file owns trigger reservations.
    var conflictingRule: Rule? {
        guard let trigger = draft?.trigger, isCreating || trigger != selection else { return nil }
        return config.rules.first { $0.trigger == trigger }
    }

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

    var availableTrigger: Trigger? { Self.availableTrigger(in: config.rules) }

    static func availableTrigger(in rules: [Rule]) -> Trigger? {
        let used = Set(rules.map(\.trigger))
        for modifiers in Self.modifierChoices {
            for edge in [Edge.right, .left, .top, .bottom] {
                let trigger = Trigger(edge: edge, modifiers: modifiers)
                if !used.contains(trigger) { return trigger }
            }
        }
        return nil
    }

    func rename(_ trigger: Trigger) {
        if sidebarSelection == .saved(trigger) {
            isRenaming = true
        } else {
            navigate(.saved(trigger, rename: true))
        }
    }

    func setName(_ text: String) {
        edit { $0.name = text.isEmpty ? nil : text }
    }

    // Menu commands should show the existing window, then use the same request as the sidebar.
    func navigate(_ destination: Destination) {
        guard pendingNavigation == nil else { return }
        switch destination {
        case .saved(let trigger, _):
            guard sidebarSelection != .saved(trigger),
                  listedRules.contains(where: { $0.trigger == trigger })
                    || conflictingRule?.trigger == trigger else { return }
        case .new:
            guard config.error == nil, availableTrigger != nil else { return }
        case .quit:
            break
        }
        if isDirty {
            pendingNavigation = destination
        } else {
            follow(destination)
        }
    }

    // Only a successful decision may continue a deferred application termination.
    func resolveNavigation(_ decision: DraftDecision) -> Bool {
        guard let destination = pendingNavigation else { return false }
        pendingNavigation = nil
        switch decision {
        case .keepEditing:
            return false
        case .save:
            save()
            guard !isDirty else { return false }
        case .discard:
            if destination != .quit {
                // Publish the saved state even if it prevents the requested navigation.
                rereadConfig()
                guard config.error == nil else { return false }
                if destination == .new && availableTrigger == nil { return false }
                if case .saved(let trigger, _) = destination,
                   !config.rules.contains(where: { $0.trigger == trigger }) { return false }
            }
            discard()
        }
        follow(destination)
        return true
    }

    private func follow(_ destination: Destination) {
        switch destination {
        case .saved(let trigger, let rename):
            selection = trigger
            isRenaming = rename
        case .new:
            // Saving a creation can use the last available trigger.
            guard let trigger = availableTrigger else { return }
            startDraft(RuleDraft(trigger: trigger))
        case .quit: return
        }
        showsJSON = false
    }

    func newRule() { navigate(.new) }

    var canDelete: Bool { !isDirty && pendingNavigation == nil && config.error == nil }

    func delete(_ target: Rule) {
        guard canDelete else { return }
        // The menu or alert may still be showing a rule that was replaced on disk.
        let original = Config(rules: config.rules)
        guard let index = original.rules.firstIndex(of: target) else {
            saveError = "The config changed on disk. Check the automation and try again."
            return
        }
        var remaining = original
        remaining.rules.remove(at: index)
        guard persist(remaining, replacing: original) else { return }
        if remaining.rules.isEmpty { showsJSON = false }
        if selection == target.trigger {
            selection = remaining.rules.indices.contains(index)
                ? remaining.rules[index].trigger : remaining.rules.last?.trigger
        }
    }

    var canDuplicate: Bool {
        !isDirty && pendingNavigation == nil && config.error == nil && availableTrigger != nil
    }

    func duplicate(_ source: Rule) {
        // A menu can outlive its row during a reload.
        guard canDuplicate, config.rules.contains(source) else { return }
        var copy = RuleDraft(source)
        let titles = Set(config.rules.map { RuleDraft($0).automationTitle })
        let stem = String(copy.automationTitle.prefix(38)) + " copy"
        var name = stem
        var number = 2
        while titles.contains(name) {
            name = "\(stem) \(number)"
            number += 1
        }
        copy.name = name
        startDraft(copy)
        showsJSON = false
    }

    private func startDraft(_ initial: RuleDraft) {
        original = Config(rules: config.rules)
        alternateAction = nil
        isCreating = true
        isRenaming = false
        draft = initial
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
        pendingNavigation = nil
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

    var canToggle: Bool { config.error == nil && !hasExternalChanges }

    func setEnabled(_ enabled: Bool, for trigger: Trigger) {
        guard canToggle, let index = config.rules.firstIndex(where: { $0.trigger == trigger }),
              config.rules[index].enabled != enabled else { return }

        // Only the saved snapshot goes to disk. Advance the draft's baseline with the same change.
        let saved = Config(rules: config.rules)
        var changed = saved
        changed.rules[index].enabled = enabled
        guard persist(changed, replacing: saved) else { return }
        if isDirty {
            original = changed
            if !isCreating && selection == trigger { draft?.enabled = enabled }
        }
    }

    func save() {
        guard let original, let draft else { return }
        guard let candidate else {
            saveError = draft.kind == .keys ? "Record a shortcut before saving." : "The command can’t be blank."
            return
        }
        guard persist(candidate, replacing: original) else { return }
        selection = draft.trigger
        discard()
    }

    private func persist(_ candidate: Config, replacing original: Config) -> Bool {
        saveError = nil
        do {
            try ConfigFile.save(candidate, replacing: original, at: url)
            config.apply(.success(candidate))
            onConfigResult?(.success(candidate))
            return true
        } catch {
            rereadConfig()
            if error is ConfigFile.SaveConflict {
                if !isDirty { saveError = "The config changed on disk. Check the automation and try again." }
            } else if config.error == nil {
                saveError = (error as? ConfigError)?.description ?? error.localizedDescription
            }
            return false
        }
    }

    private func rereadConfig() {
        let result = ConfigFile.read(from: url)
        var state = config
        state.apply(result)
        update(state)
        onConfigResult?(result)
    }
}
