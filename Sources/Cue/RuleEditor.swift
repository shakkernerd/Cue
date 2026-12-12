import AppKit
import CueCore
import SwiftUI

@MainActor
final class RuleEditorWindow: NSWindowController, NSWindowDelegate {
    private let simulation = GestureSimulation()
    let browser: RuleBrowser

    init(config: ConfigState, url: URL, emptyState: RuleBrowser.EmptyState = .empty,
         allowAccessibility: @escaping () -> Void) {
        browser = RuleBrowser(url: url, emptyState: emptyState)
        browser.update(config)
        let window = ShortcutRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 390),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Cue Rules"
        window.contentView = NSHostingView(rootView: RuleEditorView(
            browser: browser, simulation: simulation, allowAccessibility: allowAccessibility))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) { simulation.stop() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct RuleEditorView: View {
    @Bindable var browser: RuleBrowser
    let simulation: GestureSimulation
    let allowAccessibility: () -> Void
    @State private var showsJSON = false

    var body: some View {
        Group {
            if browser.emptyState == .welcome && browser.selectedDraft == nil {
                AutomationWelcome(browser: browser)
                    .onAppear { showsJSON = false }
            } else {
                editor
            }
        }
        .frame(minWidth: 580, minHeight: 355)
        .onChange(of: browser.selectedDraft) { simulation.stop() }
        .onChange(of: browser.isDirty) { simulation.stop() }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(browser.isCreating ? "New rule" : "Edge rule").font(.title.bold())
                Spacer()
                if !browser.isCreating && browser.listedRules.count > 1 {
                    Picker("Rule", selection: $browser.selection) {
                        ForEach(browser.listedRules, id: \.trigger) { rule in
                            Text("\(rule.trigger.edge.rawValue.capitalized) · \(rule.trigger.modifiers.description)")
                                .tag(Optional(rule.trigger))
                        }
                    }
                    .fixedSize()
                    .disabled(browser.isDirty)
                }
                Picker("Rule view", selection: $showsJSON) {
                    Text("Editor").tag(false)
                    Text("JSON").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if browser.showsAccessNotice {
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
            if showsJSON {
                CandidateJSONView(candidate: browser.candidate)
            } else if let rule = browser.selectedDraft {
                ScrollView {
                    HStack(alignment: .top, spacing: 24) {
                        EdgeDiagram(edge: rule.trigger.edge, phase: simulation.phase)
                            .frame(maxWidth: 300)
                        VStack(alignment: .leading, spacing: 16) {
                            GroupBox("Trigger") {
                                VStack(spacing: 8) {
                                    Picker("Screen edge", selection: Binding(
                                        get: { rule.trigger.edge },
                                        set: { edge in browser.edit { $0.trigger.edge = edge } }
                                    )) {
                                        ForEach(Edge.allCases, id: \.self) { edge in
                                            Text(edge.rawValue.capitalized).tag(edge)
                                        }
                                    }
                                    Divider()
                                    ModifierControls(browser: browser)
                                }.padding(6)
                            }
                            ActionControls(browser: browser, draft: rule)
                        }.frame(maxWidth: .infinity)
                    }
                }
            } else if browser.config.error == nil {
                AutomationWelcome(browser: browser)
            } else {
                ContentUnavailableView("Unable to load automations", systemImage: "exclamationmark.triangle")
            }

            if browser.selectedDraft != nil {
                Divider()
                HStack {
                    Text(browser.isDirty ? "Unsaved changes" : "Saved")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if browser.isDirty {
                        Button(browser.isCreating ? "Cancel" : "Discard changes") { browser.discard() }
                    } else {
                        newRuleButton
                    }
                    Button(simulation.phase.isRunning ? "Cancel gesture" : "Try gesture") {
                        if simulation.phase.isRunning {
                            simulation.stop(showCancellation: true)
                        } else if let rule = browser.selectedRule {
                            showsJSON = false
                            simulation.start(rule)
                        }
                    }
                    .disabled(browser.selectedRule == nil)
                    Button("Save rule") { browser.save() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s")
                        .disabled(!browser.isDirty || browser.selectedRule == nil || browser.hasExternalChanges || browser.config.error != nil)
                }
            }
            if browser.hasExternalChanges {
                HStack {
                    Label("The config changed on disk.", systemImage: "exclamationmark.triangle")
                    if browser.canReapply {
                        Button("Apply draft to latest rules") { browser.reapply() }
                    } else {
                        Text("Discard the draft to load the latest rules.")
                    }
                }
            }
            if let error = browser.config.error?.description ?? browser.saveError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .help(error)
            }
        }
        .onChange(of: showsJSON) {
            if showsJSON { simulation.stop() }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var newRuleButton: some View {
        let full = browser.availableTrigger == nil
        return Button("New rule") {
            browser.newRule()
            showsJSON = false
        }
        .disabled(browser.config.error != nil || full)
        .help(full ? "All edge and modifier combinations are in use." : "Create a rule")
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

private struct ModifierControls: View {
    let browser: RuleBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Hold exactly")
            ViewThatFits(in: .horizontal) {
                buttons(compact: false)
                buttons(compact: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buttons(compact: Bool) -> some View {
        HStack(spacing: 4) {
            button(.control, symbol: "⌃", compact: compact)
            button(.option, symbol: "⌥", compact: compact)
            button(.shift, symbol: "⇧", compact: compact)
            button(.command, symbol: "⌘", compact: compact)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .fixedSize()
    }

    private func button(_ modifier: Modifiers, symbol: String, compact: Bool) -> some View {
        let name = modifier.description.capitalized
        return Toggle(compact ? symbol : "\(symbol) \(name)", isOn: Binding(
            get: { browser.selectedDraft?.trigger.modifiers.contains(modifier) == true },
            set: { browser.setModifier(modifier, enabled: $0) }
        ))
        .accessibilityLabel(name)
        .help(name)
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
            ContentUnavailableView("Couldn’t encode the rules", systemImage: "exclamationmark.triangle")
        }
    }
}
