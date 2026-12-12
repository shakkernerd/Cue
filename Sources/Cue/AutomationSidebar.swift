import CueCore
import SwiftUI

extension RuleDraft {
    // The command, including its executable, belongs only in the editor and JSON.
    var displayName: String? {
        guard let name, !name.allSatisfy(\.isWhitespace) else { return nil }
        return name
    }

    var automationTitle: String {
        if let displayName { return displayName }
        return switch action {
        case .keys(let keys): "Send \(keys.modifiers.symbols)\(keys.keyName.uppercased())"
        case .shell: "Shell command"
        case nil: "Choose shortcut"
        }
    }
}

private extension Modifiers {
    var symbols: String {
        [(Self.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .compactMap { contains($0.0) ? $0.1 : nil }.joined()
    }
}

extension Trigger {
    fileprivate var edgeLabel: String { "\(edge.rawValue.capitalized) edge" }

    var gestureLabel: String {
        let names = modifiers.description.replacingOccurrences(of: "+", with: " + ").capitalized
        return modifiers.isEmpty ? edgeLabel : "\(names) + \(edgeLabel)"
    }
}

private struct AutomationRow: View {
    let rule: RuleDraft
    let isDraft: Bool

    var body: some View {
        let trigger = rule.trigger
        let modifiers = trigger.modifiers
        let edge = trigger.edgeLabel
        let gesture = trigger.gestureLabel
        let title = isDraft ? rule.displayName ?? "New automation" : rule.automationTitle
        HStack(spacing: 9) {
            Image(systemName: rule.kind == .keys ? "keyboard" : "terminal")
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Group {
                    if isDraft {
                        Text("Draft")
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text(gesture).fixedSize()
                            Text("\(modifiers.symbols) \(edge)")
                        }
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(gesture)")
        .help("\(title) · \(gesture)")
    }
}

struct AutomationMenu: View {
    let browser: RuleBrowser
    let rule: Rule

    var body: some View {
        Button("Rename", systemImage: "pencil") { browser.rename(rule.trigger) }
        Button("Duplicate", systemImage: "plus.square.on.square") { browser.duplicate(rule) }
            .disabled(!browser.canDuplicate)
        Button("Delete…", systemImage: "trash", role: .destructive) {
            browser.deletionTarget = rule
        }
        .disabled(!browser.canDelete)
    }
}

struct AutomationSidebar: View {
    let browser: RuleBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Automations")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding([.horizontal, .top], 16)
            ScrollViewReader { scroll in
                List(selection: Binding(
                    get: {
                        if case .saved(let trigger, _) = browser.pendingNavigation { return .saved(trigger) }
                        return browser.sidebarSelection
                    },
                    set: { browser.sidebarSelection = $0 }
                )) {
                    ForEach(browser.listedRules, id: \.trigger) { rule in
                        let saved = RuleDraft(rule)
                        HStack {
                            AutomationRow(rule: saved, isDraft: false)
                            Spacer(minLength: 0)
                            Toggle(isOn: Binding(
                                get: { rule.enabled },
                                set: { browser.setEnabled($0, for: rule.trigger) }
                            )) {
                                Text("Enable \(saved.automationTitle), \(rule.trigger.gestureLabel)")
                            }
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                            .overlay {
                                if browser.sidebarSelection == .saved(rule.trigger) {
                                    Capsule().stroke(.primary.opacity(0.7), lineWidth: 1.5)
                                        .allowsHitTesting(false)
                                }
                            }
                            .disabled(!browser.canToggle)
                        }
                        .tag(AutomationSelection.saved(rule.trigger))
                        .contextMenu { AutomationMenu(browser: browser, rule: rule) }
                    }
                    if browser.isCreating, let draft = browser.selectedDraft {
                        AutomationRow(rule: draft, isDraft: true)
                            .tag(AutomationSelection.draft)
                            .id(AutomationSelection.draft)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Automations")
                .onChange(of: browser.listedRules.map(\.trigger)) {
                    if case .saved(let trigger) = browser.sidebarSelection { scroll.scrollTo(trigger) }
                }
                .onChange(of: browser.sidebarSelection) {
                    switch browser.sidebarSelection {
                    case .draft: scroll.scrollTo(AutomationSelection.draft)
                    case .saved(let trigger): scroll.scrollTo(trigger)
                    case nil: break
                    }
                }
            }
            let full = browser.availableTrigger == nil
            Button {
                browser.newRule()
            } label: {
                Label("New automation", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut("n")
            .disabled(browser.config.error != nil || full)
            .help(full ? "All edge and modifier combinations are in use." : "Create an automation")
            .padding(14)
        }
        .frame(width: 240)
        .background(.regularMaterial)
    }
}
