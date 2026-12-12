import AppKit
@testable import Cue
import Testing

@MainActor
@Test func menuKeepsEditorCommandsDirectAndConfigurationUnderAdvanced() throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let menu = NSMenu()
    delegate.menuNeedsUpdate(menu)
    delegate.menuNeedsUpdate(menu)
    menu.update()

    let manage = try #require(menu.item(withTitle: "Manage Automations…"))
    let create = try #require(menu.item(withTitle: "New Automation…"))
    #expect(manage.keyEquivalent == "o")
    #expect(create.keyEquivalent == "n")
    #expect(manage.action != create.action)
    #expect(menu.item(withTitle: "Open Config") == nil)
    #expect(menu.item(withTitle: "Reload Config") == nil)
    let advanced = try #require(menu.item(withTitle: "Advanced")?.submenu)
    #expect(advanced.items.map(\.title) == ["Open Config", "Reload Config"])
    #expect(advanced.items.map(\.keyEquivalent) == [",", "r"])
    for item in [manage, create] + advanced.items {
        #expect(item.target === delegate)
        #expect(item.isEnabled)
        #expect(item.keyEquivalentModifierMask == .command)
    }
}
