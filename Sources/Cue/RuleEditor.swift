import AppKit
import CueCore
import SwiftUI

@MainActor @Observable
final class RuleBrowser {
    private(set) var config = ConfigState()
    var selection: Trigger?

    var selectedRule: Rule? {
        config.rules.first { $0.trigger == selection }
    }

    func update(_ config: ConfigState) {
        self.config = config
        // A validated trigger identifies one rule, including across action edits and reordering.
        if selectedRule == nil {
            selection = config.rules.first?.trigger
        }
    }
}

@MainActor
final class RuleEditorWindow: NSWindowController {
    let browser = RuleBrowser()

    init(config: ConfigState) {
        browser.update(config)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 355),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Cue Rules"
        window.contentView = NSHostingView(rootView: RuleEditorView(browser: browser))
        window.contentMinSize = NSSize(width: 580, height: 310)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

private struct RuleEditorView: View {
    @Bindable var browser: RuleBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let rule = browser.selectedRule {
                HStack {
                    Text("Edge rule").font(.title.bold())
                    Spacer()
                    if browser.config.rules.count > 1 {
                        Picker("Rule", selection: $browser.selection) {
                            ForEach(browser.config.rules, id: \.trigger) { rule in
                                Text("\(rule.trigger.edge.rawValue.capitalized) · \(rule.trigger.modifiers.description)")
                                    .tag(Optional(rule.trigger))
                            }
                        }
                        .fixedSize()
                    }
                }
                ScrollView {
                    HStack(alignment: .top, spacing: 24) {
                        EdgeDiagram(edge: rule.trigger.edge)
                            .frame(maxWidth: 300)
                        VStack(alignment: .leading, spacing: 16) {
                            GroupBox("Trigger") {
                                VStack(spacing: 8) {
                                    LabeledContent("Screen edge", value: rule.trigger.edge.rawValue.capitalized)
                                    Divider()
                                    LabeledContent("Hold exactly", value: rule.trigger.modifiers.description)
                                }.padding(6)
                            }
                            GroupBox("Action") {
                                VStack(alignment: .leading, spacing: 8) {
                                    switch rule.action {
                                    case .keys(let keys):
                                        LabeledContent("Perform", value: "Send keystroke")
                                        Divider()
                                        LabeledContent("Shortcut", value: keys.description)
                                    case .shell(let command):
                                        LabeledContent("Perform", value: "Run shell command")
                                        Divider()
                                        Text(verbatim: command)
                                            .font(.system(.body, design: .monospaced))
                                            .textSelection(.enabled)
                                    }
                                }.padding(6)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                }
            } else {
                ContentUnavailableView("No active rules", systemImage: "display",
                    description: Text("Use Open Config in the Cue menu to configure a rule."))
            }

            if let error = browser.config.error {
                Divider()
                Label(error.description, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .help(error.description)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
