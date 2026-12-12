import CueCore
import Foundation
import Observation

enum RuleActionKind {
    case keys, shell

    init(_ action: Action) {
        switch action {
        case .keys: self = .keys
        case .shell: self = .shell
        }
    }
}

/// A draft holds the exact rules it started from. Watcher updates continue to describe the live file.
@MainActor @Observable
final class RuleBrowser {
    private static let initialShortcut = try! KeySpec.parse("ctrl+shift+4")
    private let url: URL
    private(set) var config = ConfigState()
    private var original: Config?
    private var draft: Rule?
    private(set) var isCreating = false
    private(set) var saveError: String?
    private var alternateAction: Action?
    var selection: Trigger? {
        didSet {
            if oldValue != selection { alternateAction = nil }
        }
    }

    init(url: URL = ConfigFile.defaultURL) {
        self.url = url
    }

    var accessibilityAllowed = false
    var showsAccessNotice: Bool { !accessibilityAllowed && !isDirty && !config.rules.isEmpty }

    var listedRules: [Rule] { original?.rules ?? config.rules }
    var isDirty: Bool { draft != nil }
    var hasExternalChanges: Bool { original.map { $0.rules != config.rules } ?? false }

    private var originalRule: Rule? {
        isCreating ? nil : listedRules.first { $0.trigger == selection }
    }
    var selectedRule: Rule? { draft ?? originalRule }

    var candidate: Config {
        var rules = listedRules
        if let draft {
            if isCreating {
                rules.append(draft)
            } else if let index = rules.firstIndex(where: { $0.trigger == selection }) {
                rules[index] = draft
            }
        }
        return Config(rules: rules)
    }

    func update(_ config: ConfigState) {
        let previousAction = selectedRule?.action
        self.config = config
        if !isDirty && originalRule == nil {
            selection = config.rules.first?.trigger
        }
        if previousAction != selectedRule?.action { alternateAction = nil }
    }

    func newRule() {
        guard !isDirty, config.error == nil else { return }
        original = Config(rules: config.rules)
        alternateAction = nil
        isCreating = true
        draft = Rule(trigger: Trigger(edge: .right, modifiers: .control),
                     action: .keys(Self.initialShortcut))
        saveError = nil
    }

    func edit(_ change: (inout Rule) -> Void) {
        guard var rule = selectedRule else { return }
        change(&rule)
        saveError = nil
        if rule == originalRule {
            discard()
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
        guard let current = selectedRule?.action, RuleActionKind(current) != kind else { return }
        let next: Action
        if let alternateAction, RuleActionKind(alternateAction) == kind {
            next = alternateAction
        } else {
            switch kind {
            case .shell: next = .shell("")
            case .keys: next = .keys(Self.initialShortcut)
            }
        }
        let owner = selection
        edit { $0.action = next }
        // Returning to the original action can discard the draft and select a surviving rule.
        if selection == owner && selectedRule?.action == next { alternateAction = current }
    }

    var hasBlankCommand: Bool {
        guard case .shell(let command) = selectedRule?.action else { return false }
        return command.allSatisfy(\.isWhitespace)
    }

    func discard() {
        isCreating = false
        alternateAction = nil
        draft = nil
        original = nil
        saveError = nil
        update(config)
    }

    // A trigger is unique within a valid file. Never infer the identity of a removed rule from its index.
    private var rebasedRule: Rule? {
        guard let draft, let originalRule,
              var latest = config.rules.first(where: { $0.trigger == originalRule.trigger }) else { return nil }
        if draft.action != originalRule.action {
            guard latest.action == originalRule.action || latest.action == draft.action else { return nil }
            latest.action = draft.action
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
        let candidate = candidate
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
