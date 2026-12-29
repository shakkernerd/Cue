import AppKit
import ApplicationServices
import CueCore
import os
import ServiceManagement

private let log = Logger(subsystem: "com.shakkernerd.cue", category: "app")
/// Every observed pointer event at debug level, for diagnosing edge behavior:
/// `log stream --level debug --predicate 'subsystem == "com.shakkernerd.cue"'`.
private let timeline = Logger(subsystem: "com.shakkernerd.cue", category: "timeline")

extension ConfigState {
    // Keep presentation changes out of the live watcher. Explicit resets on access loss still cancel dwell.
    func hasSameBindings(as other: ConfigState) -> Bool {
        rules.elementsEqual(other.rules) {
            $0.trigger == $1.trigger && $0.action == $1.action && $0.enabled == $1.enabled
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let configURL = ConfigFile.defaultURL
    private var config = ConfigState()
    private var layout = Displays.currentLayout()
    private var ruleEditor: RuleEditorWindow?
    private var statusItem: NSStatusItem?
    private var trustPoll: Timer?
    private var status = WatchingStatus.empty
    private weak var openMenu: NSMenu?
    /// The last failed register or remove, with the status it started from.
    private var loginItemFailure: (status: LoginItemStatus, message: String)?

    private lazy var watcher = EdgeWatcher(
        rules: [],
        environment: EdgeWatcher.Environment(
            layout: { [unowned self] in layout },
            currentInput: {
                (CGEvent(source: nil)?.location ?? .zero,
                 Modifiers(flags: CGEventSource.flagsState(.combinedSessionState)))
            }
        ),
        fire: { [unowned self] rule in perform(rule) }
    )

    private lazy var tap = EventTap(
        onMove: { [unowned self] event in pointerMoved(event) },
        onInterruption: { [unowned self] in refreshWatching(menu: openMenu, tapInterrupted: true) }
    )

    private lazy var configWatcher = ConfigWatcher(url: configURL, queue: .main) { [weak self] in
        MainActor.assumeIsolated { self?.reloadConfig(force: false) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Watch first, so a save during the launch read is not missed; a change the read already saw is a no-op.
        configWatcher.start()
        let launch = ConfigFile.loadForLaunch(from: configURL)
        apply(launch.result, force: true)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        setUpStatusItem()
        if launch.created && config.error == nil && config.rules.isEmpty {
            showEditor(emptyState: .welcome)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        checkAccessibility()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let editor = ruleEditor, editor.browser.isDirty else { return .terminateNow }
        editRules()
        guard editor.browser.pendingNavigation == nil else { return .terminateCancel }
        editor.browser.navigate(.quit)
        return .terminateLater
    }

    @objc private func screensChanged() {
        layout = Displays.currentLayout()
        log.info("displays changed: \(self.layout.frames.map { NSStringFromRect($0) }, privacy: .public)")
    }

    // MARK: Config

    /// After the file changed, or from the menu (`force`). A missing or invalid file keeps the rules in force.
    private func reloadConfig(force: Bool) {
        apply(ConfigFile.read(from: configURL), force: force)
    }

    @objc private func reloadConfigFromMenu() {
        reloadConfig(force: true)
    }

    /// Applies a load result. Without `force`, a result that changes neither the rules nor the error is not logged.
    private func apply(_ result: Result<Config, ConfigError>, force: Bool) {
        let before = config
        config.apply(result)
        if let browser = ruleEditor?.browser, browser.config != config { browser.update(config) }
        guard force || config != before else { return }
        if let error = config.error {
            log.error("config error: \(error.description, privacy: .public)")
        } else {
            log.info("loaded \(self.config.rules.count) rule(s) from \(self.configURL.path(percentEncoded: false), privacy: .public)")
        }
        if !config.hasSameBindings(as: before) {
            watcher.setRules(config.rules)
        }
        refreshWatching(menu: openMenu)
    }

    @objc private func editRules() {
        showEditor(emptyState: .empty)
    }

    private func showEditor(emptyState: RuleBrowser.EmptyState) {
        let editor = ruleEditor ?? RuleEditorWindow(
            config: config, url: configURL, emptyState: emptyState, menuDelegate: self,
            resume: { [weak self] in self?.setPaused(false) },
            allowAccessibility: { [weak self] in self?.allowAccessibility() })
        // A pending dwell can expire before the file watcher delivers a change the editor already saw.
        editor.browser.onConfigResult = { [weak self] result in self?.apply(result, force: false) }
        ruleEditor = editor
        checkAccessibility()
        NSApp.activate(ignoringOtherApps: true)
        editor.showWindow(nil)
        editor.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func newAutomation() {
        editRules()
        ruleEditor?.browser.navigate(.new)
    }

    @objc private func openConfig() {
        do {
            try ConfigFile.createIfMissing(at: configURL)
        } catch {
            log.error("\(error.description, privacy: .public)")
        }
        if !NSWorkspace.shared.open(configURL) {
            NSWorkspace.shared.open(
                [configURL], withApplicationAt: URL(filePath: "/System/Applications/TextEdit.app"),
                configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: Accessibility and watching

    /// Only a deliberate editor or menu action may ask macOS or open Settings.
    @objc private func allowAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        {
            NSWorkspace.shared.open(url)
        }
        checkAccessibility()
    }

    @objc private func checkAccessibility() {
        refreshWatching()
    }

    /// Explicit menu requests (also after a config change) always rebuild the menu. The timer
    /// refreshes an open menu only on a transition, without re-entering menuNeedsUpdate.
    private func refreshWatching(menu: NSMenu? = nil, tapInterrupted: Bool = false) {
        let trusted = AXIsProcessTrusted()
        let enabled = watcher.enabledCount
        var running = tap.isRunning
        if watcher.pending != nil && (tapInterrupted || !running || !trusted) {
            // Discard a dwell from a lost tap even when the immediate retry succeeds.
            watcher.setRules(config.rules)
        }
        // After an interrupted tap tries to re-enable itself, leave further retries to the poll or menu.
        if !trusted || !watcher.needsPointerEvents {
            tap.stop()
            running = false
        } else if !tapInterrupted && !running && enabled > 0 && !watcher.isPaused {
            running = tap.start()
            if running {
                log.info("watching \(self.layout.frames.map { NSStringFromRect($0) }, privacy: .public)")
            } else if status != .failed {
                log.error("event tap could not start")
            }
        }

        let next = WatchingStatus(saved: config.rules.count, enabled: enabled,
                                  paused: watcher.isPaused, trusted: trusted, running: running,
                                  welcome: ruleEditor?.browser.emptyState == .welcome)
        let changed = next != status
        if changed {
            status = next
            updateIcon()
            scheduleCheck()
        }
        ruleEditor?.updateStatus(next)
        if let menu = menu ?? (changed ? openMenu : nil) {
            populateMenu(menu, trusted: trusted)
        }
    }

    // There is no activation notification when access is revoked while Cue is in the background.
    private func scheduleCheck() {
        let interval: TimeInterval
        switch status {
        case .needsAccess, .failed: interval = 1
        case .watching: interval = 5
        case .paused, .welcome, .empty, .allOff:
            trustPoll?.invalidate()
            trustPoll = nil
            return
        }
        guard trustPoll?.timeInterval != interval else { return }
        trustPoll?.invalidate()
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(checkAccessibility),
                          userInfo: nil, repeats: true)
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        trustPoll = timer
    }

    private func pointerMoved(_ event: CGEvent) {
        let location = event.location
        let delta = CGVector(
            dx: event.getDoubleValueField(.mouseEventDeltaX), dy: event.getDoubleValueField(.mouseEventDeltaY))
        let modifiers = Modifiers(flags: event.flags)
        let before = watcher.pending
        watcher.pointerMoved(to: location, delta: delta, modifiers: modifiers)
        timeline.debug(
            "move t=\(EdgeWatcher.uptime(), format: .fixed(precision: 4)) x=\(location.x) y=\(location.y) dx=\(delta.dx) dy=\(delta.dy) flags=0x\(String(event.flags.rawValue, radix: 16), privacy: .public) mods=\(modifiers.description, privacy: .public)")
        logTransition(from: before)
        if !watcher.needsPointerEvents { tap.stop() }
    }

    private func logTransition(from before: EdgeTriggerEngine.Pending?) {
        let after = watcher.pending
        guard after != before else { return }
        if let after {
            timeline.debug("armed \(Self.describe(after.rule.trigger), privacy: .public) until t=\(after.deadline, format: .fixed(precision: 4))")
        } else {
            timeline.debug("cancelled")
        }
    }

    private func perform(_ rule: Rule) {
        // A dwell can finish between permission or tap checks.
        guard AXIsProcessTrusted(), tap.isRunning else {
            log.error("not fired \(Self.describe(rule.trigger), privacy: .public): watching unavailable")
            checkAccessibility()
            return
        }
        switch rule.action {
        case .keys(let spec):
            Keystroke.post(spec)
            log.notice("fired \(Self.describe(rule.trigger), privacy: .public): keys \(spec.description, privacy: .public)")
        case .shell(let command):
            // The command text can hold secrets, so it is not logged; the trigger names the rule.
            let trigger = Self.describe(rule.trigger)
            do {
                let pid = try ShellCommand.run(command) { pid, exit in
                    if exit.succeeded {
                        log.info("shell pid \(pid) for \(trigger, privacy: .public) ended: \(exit.description, privacy: .public)")
                    } else {
                        log.error("shell pid \(pid) for \(trigger, privacy: .public) failed: \(exit.description, privacy: .public)")
                    }
                }
                log.notice("fired \(trigger, privacy: .public): shell pid \(pid)")
            } catch {
                log.error("not fired \(trigger, privacy: .public): cannot start the shell: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func describe(_ trigger: Trigger) -> String {
        "\(trigger.modifiers) + \(trigger.edge.rawValue) edge"
    }

    // MARK: Menu

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateIcon()
    }

    private func updateIcon() {
        let image = NSImage(systemSymbolName: status.symbol, accessibilityDescription: status.heading)
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    @objc private func togglePause() {
        setPaused(!watcher.isPaused)
    }

    private func setPaused(_ paused: Bool) {
        watcher.isPaused = paused
        checkAccessibility()
    }

    func menuWillOpen(_ menu: NSMenu) { openMenu = menu }

    func menuDidClose(_ menu: NSMenu) { openMenu = nil }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshWatching(menu: menu)
    }

    func populateMenu(_ menu: NSMenu, trusted: Bool) {
        menu.removeAllItems()

        menu.addItem(Self.info(status.heading))
        menu.addItem(Self.info(status.summary(saved: config.rules.count)))
        if !trusted {
            menu.addItem(Self.action("Allow in System Settings…", #selector(allowAccessibility), target: self))
        } else if status == .failed {
            menu.addItem(Self.action("Retry Watching", #selector(checkAccessibility), target: self))
        }
        if let error = config.error {
            let item = Self.info("Config error: \(error.description)")
            item.toolTip = error.description
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let manage = Self.action("Manage Automations…", #selector(editRules), key: "o", target: self)
        manage.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: nil)
        menu.addItem(manage)

        // A save in the editor can precede the file watcher's notification.
        let current = ruleEditor?.browser.config ?? config
        let canCreate = current.error == nil && RuleBrowser.availableTrigger(in: current.rules) != nil
        let create = canCreate
            ? Self.action("New Automation…", #selector(newAutomation), key: "n", target: self)
            : Self.info("New Automation…")
        create.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        menu.addItem(create)

        let paused = watcher.isPaused
        let title = paused ? "Resume Cue" : "Pause Cue"
        let pause = paused || (trusted && watcher.enabledCount > 0)
            ? Self.action(title, #selector(togglePause), target: self)
            : Self.info(title)
        pause.image = NSImage(systemSymbolName: paused ? "play" : "pause", accessibilityDescription: nil)
        menu.addItem(pause)
        menu.addItem(.separator())

        let loginItem = LoginItemStatus(SMAppService.mainApp.status)
        let toggle = Self.action("Launch at Login", #selector(toggleLaunchAtLogin), target: self)
        toggle.state = switch loginItem.mark {
        case .on: .on
        case .mixed: .mixed
        case .off: .off
        }
        menu.addItem(toggle)
        if loginItem.needsApproval {
            menu.addItem(Self.info("Launch at Login needs approval in System Settings"))
            menu.addItem(Self.action("Open Login Items Settings…", #selector(openLoginItemsSettings), target: self))
        }
        // A failure is shown only while the status is still the one it started from; once the status
        // changes (for example the user allowed Cue in System Settings) the failure no longer describes it.
        if let failure = loginItemFailure, failure.status == loginItem {
            let item = Self.info("Launch at Login failed: \(failure.message)")
            item.toolTip = failure.message
            menu.addItem(item)
        } else {
            loginItemFailure = nil
        }

        let advanced = NSMenu(title: "Advanced")
        advanced.addItem(Self.action("Open Config", #selector(openConfig), key: ",", target: self))
        advanced.addItem(Self.action("Reload Config", #selector(reloadConfigFromMenu), key: "r", target: self))
        menu.addItem(withTitle: advanced.title, action: nil, keyEquivalent: "").submenu = advanced

        menu.addItem(.separator())
        menu.addItem(Self.action("Quit Cue", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    /// Registers or removes Cue as a login item, whichever the real status calls for; the menu reads the
    /// status again the next time it opens.
    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        let before = LoginItemStatus(service.status)
        let register = before.registersOnToggle
        do {
            if register {
                try service.register()
            } else {
                try service.unregister()
            }
            loginItemFailure = nil
            log.notice("launch at login \(register ? "registered" : "removed", privacy: .public): status \(String(describing: service.status), privacy: .public)")
        } catch {
            loginItemFailure = (before, error.localizedDescription)
            log.error("launch at login \(register ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Opens the Login Items pane so the user can allow Cue; Cue never changes the setting itself.
    @objc private func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private static func action(_ title: String, _ selector: Selector, key: String = "", target: AnyObject?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = target
        return item
    }
}
