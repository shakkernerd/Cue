import AppKit
import CueCore
import SwiftUI

@MainActor
final class RuleEditorWindow: NSWindowController, NSWindowDelegate {
    private let simulation = GestureSimulation()
    let browser: RuleBrowser
    private let statusButton = NSButton()
    private let statusMenu = NSMenu()

    init(config: ConfigState, url: URL, emptyState: RuleBrowser.EmptyState = .empty,
         menuDelegate: NSMenuDelegate, resume: @escaping () -> Void, allowAccessibility: @escaping () -> Void) {
        browser = RuleBrowser(url: url, emptyState: emptyState)
        browser.update(config)
        let window = ShortcutRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 570),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Cue"
        window.contentView = NSHostingView(rootView: RuleEditorView(
            browser: browser, simulation: simulation, resume: resume, allowAccessibility: allowAccessibility))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self

        statusMenu.delegate = menuDelegate
        statusButton.title = ""
        statusButton.target = self
        statusButton.action = #selector(openStatusMenu)
        statusButton.bezelStyle = .accessoryBarAction
        statusButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        statusButton.imagePosition = .imageTrailing
        statusButton.controlSize = .small
        statusButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        let container = NSStackView(views: [statusButton])
        container.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 12)
        container.frame.size = NSSize(width: container.fittingSize.width, height: 32)
        accessory.view = container
        window.addTitlebarAccessoryViewController(accessory)
    }

    @objc private func openStatusMenu() {
        statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: statusButton.bounds.minY), in: statusButton)
    }

    func updateStatus(_ status: WatchingStatus) {
        if browser.watchingStatus != status { browser.watchingStatus = status }
        guard statusButton.title != status.title else { return }
        statusButton.title = status.title
        statusButton.setAccessibilityLabel("Cue menu, \(status.title)")
        if let container = statusButton.superview {
            container.setFrameSize(NSSize(width: container.fittingSize.width, height: container.frame.height))
        }
    }

    func windowWillClose(_ notification: Notification) { simulation.stop() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct RuleEditorView: View {
    @Bindable var browser: RuleBrowser
    let simulation: GestureSimulation
    let resume: () -> Void
    let allowAccessibility: () -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        Group {
            if browser.emptyState == .welcome && browser.selectedDraft == nil {
                AutomationWelcome(browser: browser)
                    .onAppear { browser.showsJSON = false }
            } else {
                editor
            }
        }
        .frame(minWidth: 740, minHeight: 390)
        .alert("Keep your changes?", isPresented: Binding(
            get: { browser.pendingNavigation != nil },
            set: { _ in } // Each button resolves and clears the pending request.
        )) {
            Button("Save") { resolve(.save) }
                .disabled(browser.conflictingRule != nil)
            Button("Discard", role: .destructive) { resolve(.discard) }
            Button("Keep Editing", role: .cancel) { resolve(.keepEditing) }
        } message: {
            Text(browser.pendingNavigation == .quit
                 ? "Save this draft before quitting Cue, or discard your edits."
                 : "Save this draft before switching, or discard your edits.")
        }
        .onChange(of: browser.pendingNavigation) { simulation.stop() }
        .onChange(of: browser.selectedDraft) { simulation.stop() }
        .onChange(of: browser.isDirty) { simulation.stop() }
    }

    private var editor: some View {
        HStack(spacing: 0) {
            AutomationSidebar(browser: browser)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    heading
                    Spacer()
                    Picker("View", selection: $browser.showsJSON) {
                        Text("Editor").tag(false)
                        Text("JSON").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if browser.watchingStatus == .paused {
                    HStack {
                        Label("Cue is paused", systemImage: "pause.circle")
                        Spacer()
                        Button("Resume Cue", action: resume)
                    }
                } else if browser.watchingStatus == .failed {
                    Label("Watching failed. Cue will retry automatically.", systemImage: "exclamationmark.triangle")
                } else if browser.showsAccessNotice {
                    GroupBox {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Allow Accessibility so Cue can detect gestures.")
                                Text("Turn on Cue in Privacy & Security → Accessibility.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 230, alignment: .leading)
                            Spacer()
                            Button("Open System Settings…", action: allowAccessibility)
                                .fixedSize()
                                .accessibilityHint("Opens Accessibility settings for Cue.")
                        }
                        .padding(6)
                    }
                }
                if browser.showsJSON {
                    CandidateJSONView(candidate: browser.candidate)
                } else if let rule = browser.selectedDraft {
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(spacing: 12) {
                                TriggerControls(browser: browser, trigger: rule.trigger, phase: simulation.phase)
                                ActionControls(browser: browser, draft: rule)
                            }
                            .padding(4)
                            .id("controls")
                        }
                        .onChange(of: simulation.phase) {
                            if simulation.phase == .starting { scroll.scrollTo("controls", anchor: .top) }
                        }
                    }
                } else if browser.config.error == nil {
                    AutomationWelcome(browser: browser)
                } else {
                    ContentUnavailableView("Unable to load automations", systemImage: "exclamationmark.triangle",
                                           description: Text("Choose Advanced → Open Config in the Cue menu to fix the configuration."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                feedback
                Divider()
                footer
            }
            .padding(16)
        }
        .alert("Delete “\(browser.deletionTarget.map { RuleDraft($0).automationTitle } ?? "")”?", isPresented: Binding(
            get: { browser.deletionTarget != nil },
            set: { if !$0 { browser.deletionTarget = nil } }
        ), presenting: browser.deletionTarget) { target in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { browser.delete(target) }
        } message: { target in
            Text("\(target.trigger.gestureLabel) will be available for another automation.")
        }
        .onChange(of: browser.deletionTarget) { simulation.stop() }
        .onChange(of: browser.showsJSON) {
            if browser.showsJSON {
                browser.isRenaming = false
                simulation.stop()
            }
        }
        .onChange(of: browser.isRenaming) {
            if browser.isRenaming { browser.showsJSON = false }
        }
    }

    @ViewBuilder private var heading: some View {
        if !browser.showsJSON, browser.isCreating || browser.isRenaming {
            TextField("Optional name", text: Binding(
                get: { browser.selectedDraft?.name ?? "" },
                set: { browser.setName($0) }
            ), prompt: Text("Name (optional)"))
            .accessibilityLabel("Optional name")
            .textFieldStyle(.roundedBorder)
            .focused($nameFocused)
            .id(browser.sidebarSelection)
            .onAppear { nameFocused = true }
            .onSubmit { browser.isRenaming = false }
        } else {
            Text(title)
                .font(.title2.bold())
                .lineLimit(1)
                .help(title)
            if !browser.showsJSON, let rule = browser.originalRule {
                Menu {
                    AutomationMenu(browser: browser, rule: rule)
                } label: {
                    Label("Automation options", systemImage: "ellipsis.circle")
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Automation options")
                .help("Automation options")
            }
        }
    }

    private func resolve(_ decision: RuleBrowser.DraftDecision) {
        let quitting = browser.pendingNavigation == .quit
        let proceed = browser.resolveNavigation(decision)
        if quitting { NSApp.reply(toApplicationShouldTerminate: proceed) }
    }

    private var title: String {
        if browser.showsJSON { return "Configuration" }
        return browser.selectedDraft?.automationTitle ?? "Editor"
    }

    private var footer: some View {
        HStack {
            if let rule = browser.selectedDraft {
                Text(browser.isDirty ? "Draft" : rule.enabled ? "Saved" : "Disabled")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if browser.isDirty {
                Button(browser.isCreating ? "Cancel" : "Discard") { browser.discard() }
            }
            Button(simulation.phase.isRunning ? "Cancel gesture" : "Try gesture") {
                if simulation.phase.isRunning {
                    simulation.stop(showCancellation: true)
                } else if let rule = browser.selectedRule {
                    browser.showsJSON = false
                    simulation.start(rule)
                }
            }
            .disabled(!simulation.phase.isRunning && (browser.selectedRule == nil || browser.conflictingRule != nil))
            Button("Save") { browser.save() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s")
                .disabled(!browser.isDirty || browser.selectedRule == nil || browser.conflictingRule != nil
                          || browser.hasExternalChanges || browser.config.error != nil)
        }
    }

    @ViewBuilder private var feedback: some View {
        if let conflict = browser.conflictingRule {
            HStack {
                let message = "Already used by “\(RuleDraft(conflict).automationTitle)”."
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .help(message)
                Button("View automation") { browser.navigate(.saved(conflict.trigger)) }
                    .fixedSize()
            }
        }
        if browser.hasExternalChanges {
            HStack {
                Label("The config changed on disk.", systemImage: "exclamationmark.triangle")
                if browser.canReapply {
                    Button("Apply draft to latest automations") { browser.reapply() }
                } else {
                    Text("Discard the draft to load the latest automations.")
                }
            }
        }
        if let error = browser.config.error?.description ?? browser.saveError {
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
                .help(error)
        }
    }
}

private struct AutomationWelcome: View {
    let browser: RuleBrowser

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 14) {
                EdgeDiagram(edge: .right, phase: .idle)
                    .frame(width: 180)
                    .accessibilityHidden(true)
                choices
            }
            choices
            ScrollView { choices }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var choices: some View {
        VStack(spacing: 14) {
            Text(browser.emptyState.rawValue)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Choose what happens when you push the pointer against an edge of your screen.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            GroupBox {
                HStack(spacing: 10) {
                    Image(systemName: "terminal.fill")
                        .font(.title)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open Terminal").fontWeight(.semibold)
                        Text("Control + right edge").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Use example", action: browser.useTerminalExample)
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint("Creates an unsaved draft. Try gesture skips the command.")
                }
                .padding(6)
            }
            .frame(maxWidth: 355)
            Button("Start from scratch", action: browser.newRule)
                .keyboardShortcut(browser.emptyState == .welcome ? KeyboardShortcut("n") : nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ActionControls: View {
    let browser: RuleBrowser
    let draft: RuleDraft

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Action").font(.headline)
                    Spacer()
                    Picker("Action type", selection: Binding(
                        get: { draft.kind },
                        set: { browser.selectActionKind($0) }
                    )) {
                        Text("Keystroke").tag(RuleActionKind.keys)
                        Text("Shell command").tag(RuleActionKind.shell)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if case .shell(let command) = draft.action {
                    TextField("Shell command", text: Binding(
                        get: { command },
                        set: { text in browser.edit { $0.action = .shell(text) } }
                    ), prompt: Text("open -a Terminal"), axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                } else {
                    ShortcutRecorder(keys: shortcut) { shortcut in
                        browser.edit { $0.action = .keys(shortcut) }
                    }
                    .id(browser.isCreating ? nil : browser.selection)
                }
            }
            .padding(6)
        }
    }

    private var shortcut: KeySpec? {
        if case .keys(let keys) = draft.action { return keys }
        return nil
    }
}

private struct CandidateJSONView: View {
    let candidate: Config?

    var body: some View {
        if candidate == nil {
            ContentUnavailableView("Complete the action to see JSON", systemImage: "curlybraces")
        } else if let data = try? candidate?.encoded() {
            ScrollView {
                Text(verbatim: String(decoding: data, as: UTF8.self))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
        } else {
            ContentUnavailableView("Couldn’t encode the automations", systemImage: "exclamationmark.triangle")
        }
    }
}
