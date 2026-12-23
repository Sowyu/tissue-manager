import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let manager = Manager()
    private let prefs = Preferences()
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

        begin(World.load())
    }

    private func begin(_ world: World?) {
        addMenuBarItem()
        if !Trial.isOn, !Tour.isFinished || !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() { showTour() }
        if !CGPreflightScreenCaptureAccess() { pollScreenRecording() }
        waitUntil({ AXIsProcessTrusted() }) { [self] in
            tourWindow?.tour.canMove = true
            manager.onChange = { [weak self] in self?.bar.update() }
            manager.onTrick = { [weak self] in self?.tourWindow?.tour.learn($0) }
            prefs.onChange = { [weak self] in self?.settingsChanged(from: $0) }
            manager.start(restoring: world)
            Hotkeys.start { [weak self] in self?.manager.perform($0) }
            prefs.taken = Hotkeys.register(prefs.settings)
            bar.start()
            started = true
        }
    }

    // MARK: Menu bar and settings

    private func addMenuBarItem() {
        let item = MenuBarItem(overview: { [weak self] in self?.manager.perform(.overview) }, terminal: { [weak self] in self?.manager.perform(.terminal) },
                               settings: { [weak self] in self?.showSettings() }, tour: { [weak self] in self?.showTour() })
        item.isVisible = prefs.settings.showsMenuBarIcon
        menuBarItem = item
        NSApp.mainMenu = App.mainMenu
    }

    /// Never shown, but without it Command-W and the editing keys do nothing in our windows.
    private static var mainMenu: NSMenu {
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                                     ("Select All", #selector(NSText.selectAll(_:)), "a"), ("Close", #selector(NSWindow.performClose(_:)), "w")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        let main = NSMenu()
        for menu in [NSMenu(), edit] { main.addItem(NSMenuItem()); main.items.last?.submenu = menu }
        return main
    }

    private func showSettings() {
        if settingsWindow == nil {
            let actions = SettingsActions(showTour: { [weak self] in self?.showTour() }, applyWidth: { [weak self] in self?.manager.applyWidthToAll() }, quit: { NSApp.terminate(nil) })
            let window = SettingsWindow(prefs: prefs, actions: actions)
            window.delegate = self
            settingsWindow = window
        }
        guard let window = settingsWindow else { return }
        window.makeKeyAndOrderFront(nil)
        SkyLight.focus(WindowID(window.windowNumber), pid: getpid())
    }

    func windowWillClose(_ note: Notification) {
        guard note.object as? NSWindow === settingsWindow else { return }
        settingsWindow = nil
        manager.returnFocus()
    }

    private func settingsChanged(from old: Settings) {
        let new = prefs.settings
        manager.settingsChanged(from: old)
        menuBarItem?.isVisible = new.showsMenuBarIcon
        if new.shortcuts != old.shortcuts || new.workspaceCount != old.workspaceCount { prefs.taken = Hotkeys.register(new) }
    }

    /// Someone who finished the tour before but lost a permission goes straight to that page.
    private func showTour() {
        if let tourWindow { return tourWindow.makeKeyAndOrderFront(nil) }
        let window = TourWindow { [weak self] in
            Tour.finish()
            self?.tourWindow?.close()
            self?.tourWindow = nil
        }
        if Tour.isFinished { window.tour.page = started ? .welcome : .permissions }
        tourWindow = window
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
        if allowed { return restart() }
        // Often while the tour is asking for it, rarely once you've moved on.
        DispatchQueue.main.asyncAfter(deadline: .now() + (tourWindow == nil ? 30 : 3)) { self.pollScreenRecording() }
    }

    nonisolated static let permissionCheck = "--can-capture"

    private func restart() {
        let relaunch = Process()
        relaunch.executableURL = URL(filePath: "/bin/sh")
        relaunch.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.1; done; open \"$0\"", Bundle.main.bundlePath]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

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
