import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let manager = Manager()
    private let prefs = Preferences()
    private let updater = Updater()
    private var menuBarItem: MenuBarItem?
    private var settingsWindow: SettingsWindow?
    private lazy var bar = BarLink(manager)
    private var started = false
    private var tourWindow: TourWindow?
    private var terminate: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ note: Notification) {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminate = source

        guard Trial.isOn || Placement.settle() else { return }
        if !Trial.isOn { Placement.quitOthers() }
        begin(World.load())
    }

    private func begin(_ world: World?) {
        let finished = Tour.isFinished
        prefs.onChange = { [weak self] in self?.settingsChanged(from: $0) }
        addMenuBarItem()
        if !Trial.isOn, !Tour.isFinished || !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() { showTour() }
        if !CGPreflightScreenCaptureAccess() { pollScreenRecording() }
        waitUntil({ AXIsProcessTrusted() }) { [self] in tourWindow?.tour.canMove = true }
        // On the first run, nobody's windows should start moving while they're still in System Settings.
        waitUntil({ [self] in AXIsProcessTrusted() && (finished || tourWindow.map { $0.tour.page.rawValue > Tour.Page.permissions.rawValue } ?? true) }) { [self] in
            manager.onChange = { [weak self] in self?.bar.update() }
            manager.onTrick = { [weak self] in self?.tourWindow?.tour.learn($0) }
            manager.onLocked = { [weak self] in self?.lostAccess() }
            manager.start(restoring: world)
            Hotkeys.start { [weak self] in self?.manager.perform($0) }
            prefs.taken = Hotkeys.register(prefs.settings)
            bar.start()
            started = true
        }
    }

    /// Accessibility was switched off. Asks for it back, and starts afresh once it's there.
    private func lostAccess() {
        tourWindow?.close()
        tourWindow = nil
        showTour(at: .permissions)
        waitUntil({ AXIsProcessTrusted() }) { relaunch() }
    }

    // MARK: Menu bar and settings

    private func addMenuBarItem() {
        let item = MenuBarItem(overview: { [weak self] in self?.manager.perform(.overview) }, terminal: { [weak self] in self?.manager.perform(.terminal) },
                               settings: { [weak self] in self?.showSettings() }, tour: { [weak self] in self?.showTour() },
                               update: { [weak self] in self?.checkForUpdates() })
        item.isVisible = prefs.settings.showsMenuBarIcon
        menuBarItem = item
        updater.onChange = { [weak self] in self.map { $0.menuBarItem?.show($0.updater.state) } }
        if !Trial.isOn { updater.setAutomatic(prefs.settings.checksForUpdates) }
    }

    /// Shown while one of our windows is open.
    private var mainMenu: NSMenu {
        let own = NSMenu(), edit = NSMenu(title: "Edit"), window = NSMenu(title: "Window")
        own.addItem(withTitle: "About Tissue Manager", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        own.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        own.addItem(.separator())
        own.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        own.addItem(.separator())
        own.addItem(withTitle: "Quit Tissue Manager", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                                     ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        for menu in [own, edit, window] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }

    /// With a window open we're an ordinary app: in the Dock, in Cmd-Tab and in Force Quit, so there is always a way out.
    private func updatePresence() {
        let visible = tourWindow != nil || settingsWindow != nil
        // Without a window of ours, Cmd-Q pressed in the overview or the terminal would find its way to this menu.
        NSApp.mainMenu = visible ? mainMenu : nil
        NSApp.setActivationPolicy(visible ? .regular : .accessory)
        if visible { NSApp.activate() }
    }

    @objc private func checkForUpdates() {
        Task {
            if case .available = updater.state {} else { await updater.check() }
            switch updater.state {
            case let .available(release):
                if await ask("Version \(release.version) is out", "You have \(Updater.version). It takes a few seconds, and your windows stay arranged.", yes: "Update", no: "Not Now") {
                    await updater.install(release)
                    if case let .failed(why) = updater.state { await ask("Couldn't update", why, yes: "OK") }
                }
            case .upToDate: await ask("You're up to date", "Tissue Manager \(Updater.version) is the latest version.", yes: "OK")
            case let .failed(why): await ask("Couldn't check for updates", why, yes: "OK")
            default: break
            }
        }
    }

    @discardableResult
    private func ask(_ title: String, _ text: String, yes: String, no: String? = nil) async -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: yes)
        if let no { alert.addButton(withTitle: no) }
        NSApp.activate()
        // Run from the run loop rather than from here: a dialog inside a main queue job holds up every other one, and
        // with them all swipes and windows.
        return await withCheckedContinuation { answer in
            RunLoop.main.perform { MainActor.assumeIsolated { answer.resume(returning: alert.runModal() == .alertFirstButtonReturn) } }
        }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let actions = SettingsActions(showTour: { [weak self] in self?.showTour() }, applyWidth: { [weak self] in self?.manager.applyWidthToAll() }, quit: { NSApp.terminate(nil) })
            let window = SettingsWindow(prefs: prefs, updater: updater, actions: actions)
            window.delegate = self
            settingsWindow = window
            updatePresence()
        }
        guard let window = settingsWindow else { return }
        window.makeKeyAndOrderFront(nil)
        SkyLight.focus(WindowID(window.windowNumber), pid: getpid())
    }

    func windowWillClose(_ note: Notification) {
        guard note.object as? NSWindow === settingsWindow else { return }
        settingsWindow = nil
        updatePresence()
        if started { manager.returnFocus() }
    }

    private func settingsChanged(from old: Settings) {
        let new = prefs.settings
        if started { manager.settingsChanged(from: old) }
        menuBarItem?.isVisible = new.showsMenuBarIcon
        if new.checksForUpdates != old.checksForUpdates { updater.setAutomatic(new.checksForUpdates) }
        if started, new.shortcuts != old.shortcuts || new.workspaceCount != old.workspaceCount { prefs.taken = Hotkeys.register(new) }
    }

    /// Someone who finished the tour before but lost a permission goes straight to that page.
    private func showTour(at page: Tour.Page? = nil) {
        if let tourWindow { return tourWindow.makeKeyAndOrderFront(nil) }
        let window = TourWindow { [weak self] in
            Tour.finish()
            self?.tourWindow?.close()
            self?.tourWindow = nil
            self?.updatePresence()
        }
        if let page { window.tour.page = page } else if Tour.isFinished { window.tour.page = started ? .welcome : .permissions }
        tourWindow = window
        updatePresence()
        window.makeKeyAndOrderFront(nil)
    }

    /// Without Screen Recording there are no pictures, so no animations and no overview. macOS only tells a running app
    /// "no" even after you allow it, so a fresh copy checks, and once it hears "yes" we start over.
    private func pollScreenRecording() {
        let check = Process()
        check.executableURL = Bundle.main.executableURL
        check.arguments = [App.permissionCheck]
        check.terminationHandler = { result in
            let allowed = result.terminationStatus == 0
            DispatchQueue.main.async { MainActor.assumeIsolated { self.heard(allowed) } }
        }
        try? check.run()
    }

    private func heard(_ allowed: Bool) {
        if allowed { return relaunch() }
        // Often while the tour is asking for it, rarely once you've moved on.
        DispatchQueue.main.asyncAfter(deadline: .now() + (tourWindow == nil ? 30 : 3)) { self.pollScreenRecording() }
    }

    nonisolated static let permissionCheck = "--can-capture"

    private func waitUntil(_ condition: @escaping () -> Bool, then body: @escaping () -> Void) {
        if condition() { return body() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.waitUntil(condition, then: body) }
    }

    /// Opening the app again is the way in when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let tourWindow { tourWindow.makeKeyAndOrderFront(nil) } else if menuBarItem != nil { showSettings() }
        return false
    }

    func applicationWillTerminate(_ note: Notification) {
        prefs.flush()
        guard started else { return }
        manager.stop()
        bar.stop()
    }
}

if CommandLine.arguments.contains(App.permissionCheck) { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { App() }
app.delegate = delegate
app.run()
