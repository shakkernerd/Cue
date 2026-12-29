@testable import Cue
import CueCore
import Foundation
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

@MainActor
@Test func savingAnEdgeReconcilesExternalEditsWithoutLosingOrder() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "config.json")
    let link = directory.appending(path: "linked.json")
    let left = Rule(trigger: Trigger(edge: .left, modifiers: .control), action: .shell("printf 'left'"))
    var right = Rule(trigger: Trigger(edge: .right, modifiers: .control), action: .keys(try .parse("ctrl+f19")))
    let initial = Config(rules: [left, right])
    try initial.encoded().write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: link))
    let browser = RuleBrowser(url: link)
    browser.update(live)
    browser.selection = right.trigger

    // A duplicate is invalid only in the context of the complete list.
    browser.edit { $0.trigger.edge = .left }
    browser.save()
    #expect(browser.saveError?.contains("same edge") == true)
    #expect(browser.selectedRule?.trigger.edge == .left)
    #expect(try ConfigFile.read(from: link).get() == initial)

    browser.edit { $0.trigger.edge = .bottom }
    right.action = .shell("printf '%s' 'external edit'")
    let external = Config(rules: [right, left])
    try external.encoded().write(to: file) // Watcher has not delivered this write yet.
    browser.save()
    #expect(browser.hasExternalChanges)
    #expect(browser.selectedRule?.trigger.edge == .bottom)
    #expect(try ConfigFile.read(from: link).get() == external)
    browser.reapply()
    #expect(browser.selectedRule?.action == right.action)
    right.trigger.edge = .bottom
    let expected = Config(rules: [right, left])
    let preview = try #require(browser.candidate).encoded()
    #expect(try Config.parse(preview) == expected)
    #expect(try ConfigFile.read(from: link).get() == external)
    browser.save()
    #expect(!browser.isDirty)
    #expect(browser.selection == right.trigger)
    #expect(try Data(contentsOf: link) == preview)
    #expect(try ConfigFile.read(from: link).get() == expected)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == file.path)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
}

@MainActor
@Test func failedWriteAndInvalidReloadKeepTheOriginalFileAndDraft() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "config.json")
    let initial = Config(rules: [Rule(trigger: Trigger(edge: .top, modifiers: []), action: .shell("true"))])
    let bytes = try initial.encoded()
    try bytes.write(to: file)
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    browser.edit { $0.trigger.edge = .right }
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
    defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }
    browser.navigate(.quit)
    #expect(!browser.resolveNavigation(.save))
    #expect(browser.pendingNavigation == nil)
    #expect(browser.saveError != nil)
    #expect(browser.isDirty)
    #expect(try Data(contentsOf: file) == bytes)
    try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
    try Data("incomplete".utf8).write(to: file)
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    browser.save()
    #expect(browser.config.rules == initial.rules)
    #expect(browser.selectedRule?.trigger.edge == .right)
    #expect(try Data(contentsOf: file) == Data("incomplete".utf8))
    try bytes.write(to: file)
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    browser.save()
    #expect(!browser.isDirty)
    #expect(try ConfigFile.read(from: file).get().rules.first?.trigger.edge == .right)
}

@MainActor
@Test func conflictFollowsLiteralShellBytesAndClearsWhenDiskIsRestored() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: Trigger(edge: .right, modifiers: []), action: .keys(try .parse("f20")))
    let sibling = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .shell("printf '\u{e9}'"))
    let initial = Config(rules: [first, sibling])
    try initial.encoded().write(to: file)
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    browser.edit { $0.trigger.edge = .top }

    var external = initial
    external.rules[1].action = .shell("printf 'e\u{301}'")
    let externalBytes = try external.encoded()
    try externalBytes.write(to: file)
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    #expect(browser.hasExternalChanges)
    browser.save()
    #expect(try Data(contentsOf: file) == externalBytes)

    // Start a new draft and catch an ordinary external change before watcher delivery.
    try initial.encoded().write(to: file)
    live.apply(ConfigFile.read(from: file))
    browser.discard()
    browser.update(live)
    browser.selection = first.trigger
    browser.edit { $0.trigger.edge = .top }
    external.rules[1].action = .shell("printf 'other'")
    try external.encoded().write(to: file)
    browser.save()
    try initial.encoded().write(to: file)
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    #expect(!browser.hasExternalChanges)
    #expect(browser.saveError == nil)
    #expect(browser.selectedRule?.trigger.edge == .top)
}

@MainActor
@Test func exactModifiersCanBeClearedAndConflictsCorrectedBeforeSaving() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "config.json")
    let sibling = Rule(trigger: Trigger(edge: .right, modifiers: [.option, .shift]), action: .shell("true"))
    var edited = Rule(trigger: Trigger(edge: .right, modifiers: [.control, .command]), action: .keys(try .parse("f20")))
    let original = Config(rules: [sibling, edited])
    let bytes = try original.encoded()
    try bytes.write(to: file)
    var config = ConfigState()
    config.apply(.success(original))
    let browser = RuleBrowser(url: file)
    browser.update(config)
    browser.selection = edited.trigger

    browser.setModifier(.shift, enabled: true)
    browser.setModifier(.option, enabled: true)
    #expect(browser.selectedRule?.trigger.modifiers == [.control, .option, .shift, .command])
    browser.setModifier(.command, enabled: false)
    #expect(browser.conflictingRule == nil)
    browser.setModifier(.control, enabled: false)
    #expect(browser.conflictingRule == sibling)
    browser.save()
    #expect(browser.saveError?.contains("same edge and modifiers") == true)
    #expect(try Data(contentsOf: file) == bytes)
    #expect(browser.selectedRule?.trigger.modifiers == [.option, .shift])

    browser.setModifier(.shift, enabled: false)
    #expect(browser.conflictingRule == nil)
    browser.setModifier(.option, enabled: false)
    #expect(browser.saveError == nil)
    #expect(try Data(contentsOf: file) == bytes)
    browser.save()
    edited.trigger.modifiers = []
    #expect(try ConfigFile.read(from: file).get().rules == [sibling, edited])
    #expect(browser.selectedRule == edited)
    #expect(!browser.isDirty)
}

@MainActor
@Test(arguments: [false, true])
func creatingARulePreservesItsSiblingsAndSelection(populated: Bool) throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let left = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .shell("first"))
    let top = Rule(trigger: Trigger(edge: .top, modifiers: .shift), action: .shell("second"))
    let initial = Config(rules: populated ? [left, top] : [])
    let bytes = try initial.encoded()
    try bytes.write(to: file)
    var live = ConfigState()
    live.apply(.success(initial))
    let browser = RuleBrowser(url: file)
    browser.update(live)
    browser.selection = initial.rules.last?.trigger

    browser.newRule()
    if let selected = initial.rules.last {
        browser.edit { $0.trigger = selected.trigger }
        #expect(browser.selectedRule == nil)
        #expect(browser.conflictingRule == selected)
    }
    browser.edit { $0.trigger.edge = .bottom }
    browser.newRule()
    #expect(browser.selectedDraft?.trigger.edge == .bottom)
    #expect(browser.selectedDraft?.action == nil)
    #expect(browser.selectedRule == nil)
    #expect(browser.candidate == nil)
    browser.save()
    #expect(browser.isCreating)
    #expect(try Data(contentsOf: file) == bytes)
    browser.discard()
    #expect(browser.selectedRule == initial.rules.last)
    #expect(try Data(contentsOf: file) == bytes)
    #expect(!browser.isDirty)

    browser.newRule()
    let keys = try KeySpec.parse("cmd+s")
    browser.edit { $0.action = .keys(keys) }
    browser.selectActionKind(.shell)
    #expect(browser.candidate == nil)
    browser.selectActionKind(.keys)
    let created = try #require(browser.selectedRule)
    #expect(created.action == .keys(keys))
    #expect(browser.candidate?.rules.count == initial.rules.count + 1)
    browser.save()
    browser.save()
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    #expect(live.rules == initial.rules + [created])
    #expect(browser.selection == created.trigger)
    #expect(browser.selectedRule == created)
    #expect(!browser.isDirty && !browser.isCreating)
}

@MainActor
@Test func newDraftSurvivesAnExternalInsertionWithTheSameTrigger() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try Config(rules: []).encoded().write(to: file)
    let browser = RuleBrowser(url: file)
    browser.newRule()
    browser.selectActionKind(.shell)
    browser.edit { $0.action = .shell("echo draft") }
    let draft = try #require(browser.selectedRule)
    let external = Rule(trigger: draft.trigger, action: .shell("external"))
    let bytes = try Config(rules: [external]).encoded()
    try bytes.write(to: file)
    browser.save()
    #expect(browser.hasExternalChanges)
    #expect(browser.conflictingRule == external)
    browser.navigate(.saved(external.trigger))
    #expect(browser.pendingNavigation == .saved(external.trigger))
    #expect(!browser.resolveNavigation(.keepEditing))
    #expect(browser.selectedRule == draft)
    browser.reapply()
    browser.save()
    #expect(browser.saveError?.contains("same edge") == true)
    #expect(try Data(contentsOf: file) == bytes)
    #expect(browser.isCreating)
    browser.edit { $0.trigger.edge = .bottom }
    let changed = try #require(browser.selectedRule)
    browser.save()
    #expect(try ConfigFile.read(from: file).get().rules == [external, changed])
    #expect(browser.selectedRule == changed)
}

@MainActor
@Test func shellActionDraftPreservesLiteralTextAndNeverRunsIt() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "config.json")
    let marker = directory.appending(path: "ran")
    let command = "  printf '%s' \"a b\" | cat > '\(marker.path)'\n"
    var rule = Rule(trigger: Trigger(edge: .bottom, modifiers: .control), action: .keys(try .parse("f20")))
    let sibling = Rule(trigger: Trigger(edge: .top, modifiers: .control), action: .shell("true"))
    let initial = Config(rules: [rule, sibling])
    try initial.encoded().write(to: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: file))
    let browser = RuleBrowser(url: file)
    browser.update(live)

    browser.selectActionKind(.shell)
    #expect(browser.selectedDraft?.action == .shell(""))
    #expect(browser.candidate == nil)
    browser.edit { $0.action = .shell(" \t\n") }
    browser.save()
    #expect(browser.saveError?.contains("blank") == true)
    #expect(try ConfigFile.read(from: file).get() == initial)
    browser.edit { $0.action = .shell(command) }
    #expect(browser.selectedRule?.action == .shell(command))
    browser.selectActionKind(.keys)
    #expect(browser.selectedRule == rule)
    browser.selectActionKind(.shell)
    rule.action = .shell(command)
    #expect(browser.candidate == Config(rules: [rule, sibling]))
    #expect(try ConfigFile.read(from: file).get() == initial)
    browser.save()
    #expect(try ConfigFile.read(from: file).get() == Config(rules: [rule, sibling]))
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    browser.selection = sibling.trigger
    browser.selectActionKind(.keys)
    #expect(browser.selectedDraft?.kind == .keys)
    #expect(browser.selectedRule == nil)
    #expect(browser.candidate == nil)
    browser.discard()
    #expect(browser.selectedRule == sibling)
}

@MainActor
@Test func revertingAnExternallyRemovedRuleDoesNotCarryItsCommandToTheNextRule() throws {
    let keys = Action.keys(try .parse("f20"))
    let first = Rule(trigger: Trigger(edge: .bottom, modifiers: .control), action: keys)
    let second = Rule(trigger: Trigger(edge: .top, modifiers: .control), action: keys)
    let browser = RuleBrowser()
    var live = ConfigState()
    live.apply(.success(Config(rules: [first, second])))
    browser.update(live)
    browser.selectActionKind(.shell)
    browser.edit { $0.action = .shell("printf 'first'") }
    live.apply(.success(Config(rules: [second])))
    browser.update(live)

    browser.selectActionKind(.keys)
    #expect(browser.selectedRule == second)
    browser.selectActionKind(.shell)
    #expect(browser.selectedDraft?.action == .shell(""))
}

@MainActor
@Test func newRulesStartWithoutACommandFromAnEarlierDraft() throws {
    let browser = RuleBrowser()
    let original = Rule(trigger: .init(edge: .left, modifiers: .option), action: .keys(try .parse("f20")))
    var state = ConfigState()
    state.apply(.success(Config(rules: [original])))
    browser.update(state)
    browser.selectActionKind(.shell)
    browser.edit { $0.action = .shell("printf 'existing rule draft'") }
    browser.selectActionKind(.keys)
    #expect(!browser.isDirty && browser.selectedRule == original)
    browser.newRule()
    browser.selectActionKind(.shell)
    #expect(browser.selectedDraft?.action == .shell(""))
    #expect(browser.candidate == nil)
    browser.edit { $0.action = .shell("printf 'cancelled new rule'") }
    browser.discard()
    #expect(browser.selectedRule == original)
    browser.newRule()
    browser.selectActionKind(.shell)
    #expect(browser.selectedDraft?.action == .shell(""))
    #expect(browser.candidate == nil)
}

@MainActor
@Test func newDraftUsesAnAvailableTriggerUntilAllAreTaken() throws {
    let browser = RuleBrowser()
    var config = ConfigState()
    var rules: [Rule] = []
    for count in 0..<64 {
        browser.newRule()
        let trigger = try #require(browser.selectedDraft?.trigger)
        #expect(!rules.contains { $0.trigger == trigger })
        if count == 0 { #expect(trigger == Trigger(edge: .right, modifiers: .control)) }
        if count == 16 { #expect(trigger.modifiers.isEmpty) }
        rules.append(Rule(trigger: trigger, action: .shell("true")))
        browser.discard()
        config.apply(.success(Config(rules: rules)))
        browser.update(config)
    }
    #expect(browser.availableTrigger == nil)
    browser.newRule()
    #expect(!browser.isDirty)
    browser.duplicate(rules[0])
    #expect(!browser.isDirty)

    rules.removeLast()
    config.apply(.success(Config(rules: rules)))
    browser.update(config)
    browser.duplicate(rules[0])
    #expect(browser.isCreating && browser.conflictingRule == rules[0])
}

@MainActor
private func observeDeniedAccess(_ browser: RuleBrowser) {
    let watcher = EdgeWatcher(rules: [], environment: .init(
        layout: { DisplayLayout(frames: []) }, currentInput: { (.zero, []) }), fire: { _ in })
    browser.onConfigResult = { [weak browser] result in
        guard case .success(let saved) = result else { return }
        watcher.setRules(saved.rules)
        browser?.watchingStatus = WatchingStatus(saved: saved.rules.count, enabled: watcher.enabledCount,
                                                paused: watcher.isPaused, trusted: false, running: false)
    }
}

@MainActor
@Test func accessNoticeFollowsSavedRulesAndPermissionWithoutBlockingEdits() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try ConfigFile.createIfMissing(at: file)
    let browser = RuleBrowser(url: file)
    observeDeniedAccess(browser)
    #expect(!browser.showsAccessNotice)
    browser.newRule()
    browser.edit { $0.action = .shell("open -a Terminal") }
    #expect(!browser.showsAccessNotice)
    browser.save()
    #expect(browser.showsAccessNotice)

    browser.edit { $0.trigger.edge = .left }
    #expect(!browser.showsAccessNotice)
    browser.save()
    #expect(try ConfigFile.read(from: file).get().rules.first?.trigger.edge == .left)
    #expect(browser.showsAccessNotice)
    let trigger = try #require(browser.selection)
    browser.setEnabled(false, for: trigger)
    #expect(!browser.showsAccessNotice)
    browser.setEnabled(true, for: trigger)
    #expect(browser.showsAccessNotice)
    browser.watchingStatus = .watching(1)
    #expect(!browser.showsAccessNotice)
    browser.watchingStatus = .needsAccess
    #expect(browser.showsAccessNotice)
    browser.update(ConfigState())
    browser.watchingStatus = .empty
    #expect(!browser.showsAccessNotice)
}

@MainActor
@Test func welcomeExampleIsAnOptionalDraftUntilTheFirstSave() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "config.json")
    var state = ConfigState()
    state.apply(ConfigFile.load(from: file))
    let browser = RuleBrowser(url: file, emptyState: .welcome)
    observeDeniedAccess(browser)
    browser.update(state)
    browser.useTerminalExample()
    let example = Rule(trigger: Trigger(edge: .right, modifiers: .control), action: .shell("open -a Terminal"),
                       name: "Open Terminal")
    #expect(browser.selectedRule == example)
    #expect(browser.isCreating && !browser.showsAccessNotice)
    #expect(try ConfigFile.read(from: file).get().rules.isEmpty)
    browser.discard()
    #expect(browser.emptyState == .welcome)
    browser.newRule()
    browser.useTerminalExample() // An old button action must not overwrite the new draft.
    #expect(browser.selectedDraft != nil && browser.selectedRule == nil)
    browser.discard()
    browser.useTerminalExample()
    browser.save()
    #expect(try ConfigFile.read(from: file).get().rules == [example])
    #expect(browser.showsAccessNotice)
    browser.useTerminalExample()
    #expect(!browser.isDirty)
    browser.update(state) // Last automation removed.
    #expect(browser.emptyState == .empty)
    state.apply(.failure(ConfigError("invalid")))
    browser.update(state)
    browser.useTerminalExample()
    #expect(!browser.isDirty)
}

@MainActor
@Test func sidebarKeepsDraftIdentitySeparateFromSavedTriggers() throws {
    let browser = RuleBrowser()
    let first = Rule(trigger: Trigger(edge: .right, modifiers: .control), action: .shell("open -a Terminal"))
    let second = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .keys(try .parse("shift+command+5")))
    var live = ConfigState()
    live.apply(.success(Config(rules: [first, second])))
    browser.update(live)
    #expect(RuleDraft(first).automationTitle == "Shell command")
    #expect(RuleDraft(second).automationTitle == "Send ⇧⌘5")

    browser.sidebarSelection = .saved(second.trigger)
    browser.sidebarSelection = nil
    browser.sidebarSelection = .saved(Trigger(edge: .bottom, modifiers: []))
    #expect(browser.selectedRule == second)
    browser.newRule()
    browser.sidebarSelection = .saved(first.trigger)
    #expect(browser.sidebarSelection == .draft)
    #expect(browser.selectedDraft?.automationTitle == "Choose shortcut")
    #expect(browser.candidate == nil)
    browser.discard()
    #expect(browser.selectedRule == second)

    browser.edit { $0.trigger = first.trigger }
    browser.sidebarSelection = .saved(first.trigger)
    #expect(browser.sidebarSelection == .saved(second.trigger))
    #expect(browser.listedRules == [first, second])
    #expect(browser.candidate?.rules == [first, Rule(trigger: first.trigger, action: second.action)])
}

@MainActor
@Test func namesFollowTriggersThroughCreationRenameAndClear() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let name = String(repeating: "Focus ", count: 40)
    let first = Rule(trigger: Trigger(edge: .top, modifiers: []), action: .shell("echo private"), name: name)
    try Config(rules: [first]).encoded().write(to: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: file))
    let browser = RuleBrowser(url: file)
    browser.update(live)
    browser.newRule()
    browser.setName(name)
    #expect(browser.selectedDraft?.name == name && browser.candidate == nil)
    browser.edit { $0.action = .shell("open -a Terminal") }
    browser.save()
    let saved = try ConfigFile.read(from: file).get()
    #expect(saved.rules.map { RuleDraft($0).automationTitle } == [name, name])
    #expect(browser.selection == saved.rules.last?.trigger)

    browser.rename(first.trigger)
    #expect(browser.isRenaming && browser.selection == first.trigger)
    browser.setName("")
    #expect(browser.selectedDraft?.automationTitle == "Shell command")
    browser.rename(saved.rules[1].trigger)
    #expect(browser.selection == first.trigger)
    #expect(!browser.resolveNavigation(.keepEditing))
    #expect(browser.isRenaming && browser.selection == first.trigger)
    let preview = try #require(browser.candidate).encoded()
    browser.rename(saved.rules[1].trigger)
    #expect(browser.resolveNavigation(.save))
    #expect(browser.isRenaming && browser.selection == saved.rules[1].trigger)
    #expect(try Data(contentsOf: file) == preview)
    live.apply(ConfigFile.read(from: file))
    let reopened = RuleBrowser(url: file)
    reopened.update(live)
    #expect(reopened.listedRules.map { RuleDraft($0).automationTitle } == ["Shell command", name])
    #expect(reopened.selectedRule?.name == nil)
}

@MainActor
@Test func nameReplayRejectsDivergenceAndPreservesIndependentByteEdits() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var rule = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .shell("echo é"), name: "Café")
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    func reload() throws {
        try Config(rules: [rule]).encoded().write(to: file)
        live.apply(ConfigFile.read(from: file))
        browser.update(live)
    }
    try reload()
    browser.setName("Cafe\u{301}")
    #expect(browser.isDirty)
    rule.action = .shell("echo e\u{301}")
    try reload()
    browser.reapply()
    browser.save()
    rule.name = "Cafe\u{301}"
    #expect(try ConfigFile.read(from: file).get().rules == [rule])

    browser.edit { $0.action = .shell("true") }
    rule.name = "Café"
    try Config(rules: [rule]).encoded().write(to: file)
    browser.save() // Before the file watcher delivers the external rename.
    #expect(browser.hasExternalChanges)
    browser.reapply()
    #expect(browser.selectedRule?.action == .shell("true"))
    #expect(browser.selectedRule?.name?.utf8.elementsEqual("Café".utf8) == true)
    browser.setName("Local")
    rule.name = "Cafe\u{301}"
    try reload()
    #expect(!browser.canReapply)
    browser.reapply()
    #expect(browser.selectedRule?.name == "Local")
    #expect(try ConfigFile.read(from: file).get().rules == [rule])
}

@Test func renamingDoesNotReplaceLiveBindings() {
    var rule = Rule(trigger: Trigger(edge: .right, modifiers: .control), action: .shell("echo é"))
    var original = ConfigState()
    original.apply(.success(Config(rules: [rule])))
    var latest = ConfigState()
    rule.name = "Open Terminal"
    latest.apply(.success(Config(rules: [rule])))
    #expect(latest != original)
    #expect(latest.hasSameBindings(as: original))
    rule.enabled = false
    latest.apply(.success(Config(rules: [rule])))
    #expect(!latest.hasSameBindings(as: original))
    rule.enabled = true
    rule.action = .shell("echo e\u{301}")
    latest.apply(.success(Config(rules: [rule])))
    #expect(!latest.hasSameBindings(as: original))
}

@MainActor
@Test func switchesSaveOnlyTheTargetWhileEditingOrCreating() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: Trigger(edge: .top, modifiers: []), action: .shell("  echo e\u{301}\n"), name: "Café")
    let second = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .keys(try .parse("cmd+a")))
    var saved = Config(rules: [first, second])
    try saved.encoded().write(to: file)
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    browser.onConfigResult = { result in
        live.apply(result)
        browser.update(live)
    }
    defer { browser.onConfigResult = nil }
    browser.edit { $0.trigger.edge = .right }
    browser.setName("Draft name")
    for index in saved.rules.indices.reversed() {
        browser.setEnabled(false, for: saved.rules[index].trigger)
        saved.rules[index].enabled = false
        #expect(live.rules == saved.rules)
        #expect(try ConfigFile.read(from: file).get() == saved)
        #expect(browser.selection == first.trigger)
        #expect(browser.selectedRule?.trigger.edge == .right)
        #expect(browser.isDirty && !browser.hasExternalChanges)
    }
    browser.save()
    saved.rules[0].trigger.edge = .right
    saved.rules[0].name = "Draft name"
    #expect(try ConfigFile.read(from: file).get() == saved)
    browser.newRule()
    browser.setEnabled(true, for: saved.rules[0].trigger)
    saved.rules[0].enabled = true
    #expect(browser.isCreating && !browser.hasExternalChanges)
    #expect(browser.selectedDraft?.enabled == true)
    #expect(browser.candidate == nil)
    browser.discard()
    #expect(try ConfigFile.load(from: file).get() == saved)
}

@MainActor
@Test func failedOrConflictingSwitchKeepsDraftAndFile() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let rule = Rule(trigger: Trigger(edge: .top, modifiers: []), action: .shell("true"))
    var saved = Config(rules: [rule])
    try saved.encoded().write(to: file)
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    live.apply(ConfigFile.read(from: file))
    browser.update(live)
    browser.edit { $0.trigger.edge = .bottom }
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
    defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }
    browser.setEnabled(false, for: rule.trigger)
    #expect(browser.saveError != nil)
    #expect(browser.selectedRule?.enabled == true)
    #expect(try ConfigFile.read(from: file).get() == saved)
    try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
    saved.rules[0].action = .shell("external")
    try saved.encoded().write(to: file)
    browser.setEnabled(false, for: rule.trigger)
    #expect(browser.hasExternalChanges && !browser.canToggle)
    #expect(try ConfigFile.read(from: file).get() == saved)
    #expect(browser.selectedRule?.trigger.edge == .bottom)
    browser.reapply()
    #expect(browser.selectedRule?.action == .shell("external"))
    #expect(browser.selectedRule?.enabled == true)
}

@MainActor
@Test func navigationContinuesOnlyAfterASuccessfulDecision() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: .init(edge: .left, modifiers: []), action: .shell("first"))
    let second = Rule(trigger: .init(edge: .top, modifiers: []), action: .shell("second"))
    let initial = Config(rules: [first, second])
    try initial.encoded().write(to: file)
    var live = ConfigState()
    live.apply(.success(initial))
    let browser = RuleBrowser(url: file)
    browser.update(live)

    browser.edit { $0.trigger = second.trigger }
    browser.showsJSON = true
    browser.sidebarSelection = .saved(first.trigger)
    #expect(browser.pendingNavigation == nil)
    browser.sidebarSelection = .saved(second.trigger)
    browser.newRule()
    #expect(browser.pendingNavigation == .saved(second.trigger))
    #expect(!browser.resolveNavigation(.save))
    #expect(browser.selection == first.trigger)
    #expect(browser.saveError != nil && browser.isDirty && browser.showsJSON)
    #expect(browser.pendingNavigation == nil)

    browser.edit { $0.trigger.edge = .bottom }
    browser.navigate(.quit)
    #expect(!browser.resolveNavigation(.keepEditing))
    #expect(browser.isDirty && browser.selectedRule?.trigger.edge == .bottom)
    browser.newRule()
    #expect(browser.resolveNavigation(.save))
    #expect(browser.isCreating && !browser.showsJSON)
    #expect(try ConfigFile.read(from: file).get().rules.map(\.trigger.edge) == [.bottom, .top])
    browser.sidebarSelection = .saved(second.trigger)
    #expect(browser.resolveNavigation(.discard))
    #expect(!browser.isDirty && browser.selectedRule == second)
}

@MainActor
@Test func pendingDestinationFollowsReorderButNeverFallsBackToAnotherRow() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: .init(edge: .left, modifiers: []), action: .shell("first"))
    let second = Rule(trigger: .init(edge: .top, modifiers: []), action: .shell("second"))
    var live = ConfigState()
    live.apply(.success(Config(rules: [first, second])))
    let browser = RuleBrowser(url: file)
    browser.update(live)
    browser.onConfigResult = { live.apply($0) }

    browser.newRule()
    browser.navigate(.saved(second.trigger))
    let reordered = try Config(rules: [second, first]).encoded()
    try reordered.write(to: file)
    #expect(browser.resolveNavigation(.discard))
    #expect(browser.selectedRule == second)
    #expect(live.rules == [second, first] && browser.config == live)
    #expect(try Data(contentsOf: file) == reordered)

    browser.edit { $0.trigger.edge = .bottom }
    browser.showsJSON = true
    let draftJSON = try browser.candidate?.encoded()
    browser.navigate(.saved(first.trigger))
    let remaining = try Config(rules: [second]).encoded()
    try remaining.write(to: file)
    #expect(!browser.resolveNavigation(.discard))
    #expect(live.rules == [second] && browser.config == live)
    #expect(browser.hasExternalChanges)
    #expect(browser.pendingNavigation == nil)
    #expect(browser.selection == second.trigger && browser.selectedRule?.trigger.edge == .bottom)
    #expect(browser.showsJSON)
    #expect(try browser.candidate?.encoded() == draftJSON)
    #expect(try Data(contentsOf: file) == remaining)
    browser.navigate(.quit)
    #expect(!browser.resolveNavigation(.save))
    #expect(browser.isDirty)
    browser.navigate(.quit)
    #expect(browser.resolveNavigation(.discard))
    #expect(!browser.isDirty)
    #expect(try ConfigFile.read(from: file).get().rules == [second])
}

@MainActor
@Test(arguments: [nil, Data("{".utf8)] as [Data?])
func pendingDiscardPublishesReadFailureAndKeepsTheDraft(_ invalidBytes: Data?) throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: .init(edge: .left, modifiers: []), action: .shell("first"))
    let second = Rule(trigger: .init(edge: .top, modifiers: []), action: .shell("second"))
    var live = ConfigState()
    live.apply(.success(Config(rules: [first, second])))
    let browser = RuleBrowser(url: file)
    browser.update(live)
    browser.onConfigResult = { live.apply($0) }

    browser.setName("Unsaved first")
    browser.showsJSON = true
    browser.navigate(.saved(second.trigger))
    let draft = try #require(browser.candidate)
    if let invalidBytes { try invalidBytes.write(to: file) }

    #expect(!browser.resolveNavigation(.discard))
    #expect(live.error != nil && live.rules == [first, second] && browser.config == live)
    #expect(browser.pendingNavigation == nil)
    #expect(browser.isDirty && browser.showsJSON && browser.selection == first.trigger)
    #expect(browser.candidate == draft)
    if let invalidBytes {
        #expect(try Data(contentsOf: file) == invalidBytes)
    } else {
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@MainActor
@Test func conflictNavigationTracksTheLiveOwnerAndProtectsTheDraft() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let source = Rule(trigger: Trigger(edge: .left, modifiers: []), action: .shell("true"))
    var target = Rule(trigger: Trigger(edge: .right, modifiers: []), action: .shell("echo private"))
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    func reload(_ rules: [Rule]) throws {
        try Config(rules: rules).encoded().write(to: file)
        live.apply(ConfigFile.read(from: file))
        browser.update(live)
    }

    try reload([source, target])
    browser.edit { $0.action = .shell("echo edited") }
    #expect(browser.conflictingRule == nil)
    browser.edit { $0.trigger = target.trigger }
    #expect(browser.conflictingRule.map(RuleDraft.init)?.automationTitle == "Shell command")
    target.action = .keys(try .parse("cmd+k"))
    target.name = "Focus mode"
    try reload([target, source])
    let conflict = try #require(browser.conflictingRule)
    #expect(RuleDraft(conflict).automationTitle == "Focus mode")
    #expect(conflict == target)
    browser.navigate(.saved(conflict.trigger))
    try Config(rules: [source]).encoded().write(to: file)
    #expect(!browser.resolveNavigation(.discard))
    #expect(browser.conflictingRule == nil)
    #expect(browser.selectedRule?.action == .shell("echo edited"))

    try reload([source, target])
    browser.navigate(.saved(target.trigger))
    #expect(browser.resolveNavigation(.discard))
    #expect(browser.selectedRule == target)
    #expect(browser.conflictingRule == nil)
}

@MainActor
@Test func duplicatingFromAnotherRowPreservesTheSourceAndRequiresAFreeTrigger() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: .init(edge: .left, modifiers: []), action: .shell("true"), name: "Shell command copy")
    let source = Rule(trigger: .init(edge: .right, modifiers: .option), action: .shell("echo e\u{301}  "))
    let initial = Config(rules: [first, source])
    try initial.encoded().write(to: file)
    var live = ConfigState()
    live.apply(.success(initial))
    let browser = RuleBrowser(url: file)
    browser.update(live)

    browser.showsJSON = true
    browser.duplicate(source)
    #expect(!browser.showsJSON)
    var copy = source
    copy.name = "Shell command copy 2"
    #expect(browser.sidebarSelection == .draft)
    #expect(browser.selectedRule == copy)
    #expect(browser.conflictingRule == source)
    browser.duplicate(first)
    #expect(browser.selectedRule == copy)
    browser.discard()
    #expect(browser.selectedRule == first)
    #expect(try ConfigFile.read(from: file).get() == initial)

    browser.duplicate(source)
    browser.save()
    #expect(browser.isDirty)
    #expect(try ConfigFile.read(from: file).get() == initial)
    copy.trigger.edge = .bottom
    browser.edit { $0.trigger = copy.trigger }
    #expect(browser.conflictingRule == nil)
    browser.save()
    browser.save()
    #expect(browser.sidebarSelection == .saved(copy.trigger))
    #expect(try ConfigFile.read(from: file).get().rules == [first, source, copy])
}

@MainActor
@Test func duplicatingASelectedShortcutRejectsStaleMenuItemsAndNavigatesToTheLiveConflict() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var source = Rule(trigger: .init(edge: .top, modifiers: []), action: .keys(try .parse("cmd+k")), name: "Find")
    let browser = RuleBrowser(url: file)
    var live = ConfigState()
    func reload() throws {
        try Config(rules: [source]).encoded().write(to: file)
        live.apply(ConfigFile.read(from: file))
        browser.update(live)
    }

    try reload()
    browser.duplicate(source)
    #expect(browser.selectedRule?.action == source.action)
    #expect(browser.selectedRule?.name == "Find copy")
    #expect(browser.conflictingRule == source)
    let previous = source
    source.name = "Search"
    try reload()
    #expect(browser.hasExternalChanges)
    #expect(browser.conflictingRule == source)
    browser.navigate(.saved(source.trigger))
    #expect(browser.resolveNavigation(.discard))
    #expect(browser.selectedRule == source)
    browser.duplicate(previous)
    #expect(!browser.isDirty)
}

@MainActor
@Test func deletingSavedAutomationsKeepsOrderAndRevokesPendingGestures() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let left = Rule(trigger: .init(edge: .left, modifiers: []), action: .shell("  printf 'e\u{301}'\n"))
    let right = Rule(trigger: .init(edge: .right, modifiers: .control), action: .shell("true"))
    let top = Rule(trigger: .init(edge: .top, modifiers: []), action: .keys(try .parse("f20")), name: "Top shortcut", enabled: false)
    let bottom = Rule(trigger: .init(edge: .bottom, modifiers: []), action: .shell("true"))
    let initial = Config(rules: [left, right, top, bottom])
    try initial.encoded().write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    var state = ConfigState()
    state.apply(.success(initial))
    let browser = RuleBrowser(url: file)
    browser.update(state)
    let edge = CGPoint(x: 99, y: 50)
    let watcher = EdgeWatcher(
        rules: initial.rules, environment: .init(
            layout: { DisplayLayout(frames: [CGRect(x: 0, y: 0, width: 100, height: 100)]) },
            currentInput: { (edge, .control) }
        ), fire: { _ in Issue.record("Deleted rule fired") })
    browser.onConfigResult = { result in
        if case .success(let config) = result { watcher.setRules(config.rules) }
    }
    watcher.pointerMoved(to: edge, delta: .init(dx: 4, dy: 0), modifiers: .control)
    #expect(watcher.pending?.rule == right)
    browser.delete(right) // Context menu on an unselected row.
    #expect(watcher.pending == nil)
    #expect(browser.selectedRule == left)
    #expect(try ConfigFile.read(from: file).get().rules == [left, top, bottom])
    browser.selection = top.trigger
    browser.delete(top)
    #expect(browser.selectedRule == bottom)
    browser.delete(bottom)
    #expect(browser.selectedRule == left)
    browser.showsJSON = true
    browser.delete(left)
    #expect(!browser.showsJSON)
    #expect(browser.sidebarSelection == nil)
    #expect(try ConfigFile.read(from: file).get().rules.isEmpty)
    #expect(browser.emptyState == .empty && !browser.showsAccessNotice)
    #expect(!ConfigFile.loadForLaunch(from: file).created)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    browser.newRule()
    #expect(browser.isCreating)
}

@MainActor
@Test func deletionRejectsDraftsStaleTargetsAndUnwritableFiles() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = Rule(trigger: .init(edge: .left, modifiers: []), action: .shell("printf 'é'"))
    let second = Rule(trigger: .init(edge: .top, modifiers: []), action: .shell("true"))
    let initial = Config(rules: [first, second])
    try initial.encoded().write(to: file)
    let browser = RuleBrowser(url: file)
    var state = ConfigState()
    state.apply(.success(initial))
    browser.update(state)
    var delivered = [Config]()
    browser.onConfigResult = { result in
        if case .success(let config) = result { delivered.append(config) }
    }
    browser.rename(first.trigger)
    browser.setName("Renamed draft")
    browser.delete(second)
    #expect(browser.selectedDraft?.name == "Renamed draft")
    browser.edit { $0.trigger.edge = .right }
    browser.delete(second)
    #expect(browser.selectedRule?.trigger.edge == .right)
    browser.discard()
    browser.newRule()
    browser.delete(first)
    #expect(browser.isCreating)
    browser.discard()
    #expect(try ConfigFile.read(from: file).get() == initial)

    var edited = first
    edited.action = .shell("printf 'e\u{301}'")
    let external = Config(rules: [second, edited])
    let bytes = try external.encoded()
    try bytes.write(to: file)
    browser.delete(first) // The watcher has not delivered the reorder and edit yet.
    #expect(browser.saveError != nil)
    #expect(browser.selectedRule == edited)
    browser.delete(first) // The alert still refers to the old command with the same trigger.
    #expect(try Data(contentsOf: file) == bytes)

    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
    defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }
    browser.delete(edited)
    #expect(browser.saveError != nil)
    #expect(browser.listedRules == external.rules)
    #expect(browser.selectedRule == edited)
    #expect(try Data(contentsOf: file) == bytes)
    #expect(delivered == [external, external])
}
