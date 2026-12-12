import AppKit
import CueCore
import SwiftUI

@MainActor
final class RuleEditorWindow: NSWindowController, NSWindowDelegate {
    private let simulation = GestureSimulation()
    let browser: RuleBrowser

    init(config: ConfigState, url: URL, allowAccessibility: @escaping () -> Void) {
        browser = RuleBrowser(url: url)
        browser.update(config)
        let window = ShortcutRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 390),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Cue Rules"
        window.contentView = NSHostingView(rootView: RuleEditorView(
            browser: browser, simulation: simulation, allowAccessibility: allowAccessibility))
        window.contentMinSize = NSSize(width: 580, height: 355)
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
            } else if let rule = browser.selectedRule {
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
                            GroupBox("Action") {
                                VStack(alignment: .leading, spacing: 8) {
                                    Picker("Perform", selection: Binding(
                                        get: { RuleActionKind(rule.action) },
                                        set: { browser.selectActionKind($0) }
                                    )) {
                                        Text("Send keystroke").tag(RuleActionKind.keys)
                                        Text("Run shell command").tag(RuleActionKind.shell)
                                    }
                                    Divider()
                                    switch rule.action {
                                    case .keys(let keys):
                                        LabeledContent("Shortcut") {
                                            ShortcutRecorder(keys: keys) { shortcut in
                                                browser.edit { $0.action = .keys(shortcut) }
                                            }
                                            .id(browser.selection)
                                        }
                                    case .shell(let command):
                                        LabeledContent("Command") {
                                            TextField("Command", text: Binding(
                                                get: { command },
                                                set: { text in browser.edit { $0.action = .shell(text) } }
                                            ), prompt: Text("open -a Terminal"), axis: .vertical)
                                            .lineLimit(1...4)
                                            .font(.system(.body, design: .monospaced))
                                            .autocorrectionDisabled()
                                        }
                                    }
                                }.padding(6)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("No active rules", systemImage: "display")
                } actions: {
                    newRuleButton
                }
            }

            if let rule = browser.selectedRule {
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
                        } else {
                            showsJSON = false
                            simulation.start(rule)
                        }
                    }
                    Button("Save rule") { browser.save() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s")
                        .disabled(!browser.isDirty || browser.hasBlankCommand || browser.hasExternalChanges || browser.config.error != nil)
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
        .onChange(of: browser.selectedRule) { simulation.stop() }
        .onChange(of: browser.isDirty) { simulation.stop() }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var newRuleButton: some View {
        Button("New rule") { browser.newRule() }
            .disabled(browser.config.error != nil)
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
            get: { browser.selectedRule?.trigger.modifiers.contains(modifier) == true },
            set: { browser.setModifier(modifier, enabled: $0) }
        ))
        .accessibilityLabel(name)
        .help(name)
    }
}

private struct CandidateJSONView: View {
    let candidate: Config

    var body: some View {
        if let data = try? candidate.encoded() {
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
