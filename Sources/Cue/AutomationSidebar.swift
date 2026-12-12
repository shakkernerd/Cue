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

private struct AutomationRow: View {
    let rule: RuleDraft
    let isDraft: Bool

    var body: some View {
        let trigger = rule.trigger
        let edge = "\(trigger.edge.rawValue.capitalized) edge"
        let modifiers = trigger.modifiers
        let names = modifiers.description.replacingOccurrences(of: "+", with: " + ").capitalized
        let gesture = modifiers.isEmpty ? edge : "\(names) + \(edge)"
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
    }
}

struct AutomationSidebar: View {
    let browser: RuleBrowser
    let onNavigate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Automations")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding([.horizontal, .top], 16)
            ScrollViewReader { scroll in
                List(selection: Binding(
                    get: { browser.sidebarSelection },
                    set: { selection in
                        guard let selection, selection != browser.sidebarSelection else { return }
                        browser.sidebarSelection = selection
                        if browser.sidebarSelection == selection { onNavigate() }
                    }
                )) {
                    ForEach(browser.listedRules, id: \.trigger) { rule in
                        AutomationRow(rule: RuleDraft(rule), isDraft: false)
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
                .disabled(browser.isDirty)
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
                onNavigate()
            } label: {
                Label("New automation", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .disabled(browser.isDirty || browser.config.error != nil || full)
            .help(full ? "All edge and modifier combinations are in use." : "Create an automation")
            .padding(14)
        }
        .frame(width: 240)
        .background(.regularMaterial)
    }
}
