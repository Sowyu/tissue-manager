import AppKit
import TissueTerminal

/// Pictures being taken, and who is waiting for them.
private final class Shoot {
    private let ids: Set<WindowID>
    private let taken = Date()
    private var images: [WindowID: Snapshot]?
    private var then: (([WindowID: Snapshot]) -> Void)?

    init(_ ids: Set<WindowID>, by stage: Stage) {
        self.ids = ids
        stage.photograph(ids) { [self] in
            images = $0
            then?($0)
        }
    }

    /// Fingers can rest on the pad for a while before moving, so pictures go stale quickly.
    func covers(_ wanted: Set<WindowID>) -> Bool { wanted.isSubset(of: ids) && Date().timeIntervalSince(taken) < 0.3 }

    func whenReady(_ body: @escaping ([WindowID: Snapshot]) -> Void) {
        if let images { body(images) } else { then = body }
    }
}

/// Ties it together: listens to apps, keys and fingers, changes the `World`, and makes the screen match it.
@MainActor
final class Manager {
    struct Managed {
        let app: AppAX
        var title: String
        /// Where a floating window belongs; tiled windows get theirs from the layout.
        var floatFrame: CGRect
    }

    /// Called whenever the bar should redraw.
    var onChange: () -> Void = {}
    /// Something the tour teaches was just done.
    var onTrick: (Tour.Trick) -> Void = { _ in }
    /// Accessibility was switched off.
    var onLocked: () -> Void = {}

    private(set) var world = World()
    private(set) var windows: [WindowID: Managed] = [:] {
        didSet { if windows.keys != oldValue.keys { watchWindows() } }
    }
    private var apps: [pid_t: AppAX] = [:]
    private var stage: Stage
    private let border = Border()
    /// Built the first time it's wanted: until then there is no shell running and no memory spent.
    private lazy var terminal: DropTerminal = {
        let terminal = DropTerminal()
        terminal.look = Manager.terminalLook
        terminalExists = true
        return terminal
    }()
    private var terminalExists = false
    private let trackpad = Trackpad()

    /// The frame each window was last told to take, so only real changes are sent.
    private var placed: [WindowID: CGRect] = [:]
    /// The size it then really took. Terminals round to whole characters, for one.
    private var taken: [WindowID: CGSize] = [:]
    /// The smallest it has ever been seen. Its minimum can't be more than that.
    private var smallest: [WindowID: CGSize] = [:]
    /// Windows that aren't where they should be, and how often they've been asked.
    private var misses: [WindowID: Miss] = [:]
    private var check: DispatchWorkItem?
    /// Hidden, minimised and fullscreen windows, and where they were last put.
    private var away: [WindowID: (window: Managed, placed: CGRect?)] = [:]
    /// The keyboard is in a window we don't manage: one on another display, or a pop-up.
    private var outside = false

    private struct Miss { let want: CGRect; var count = 0; var last = 0.0 }
    /// How many requests each app is still working on.
    private var placing: [pid_t: Int] = [:] { didSet { stage.holds = !placing.isEmpty } }
    /// Accessibility was switched off while we were running.
    private var locked = false
    private var quits: NSKeyValueObservation?
    /// The stage is waiting for its first pictures; whatever happens meanwhile runs right after it goes up.
    private var raising = false
    private var waiting: [() -> Void] = []
    /// Pictures taken as fingers touched down, ahead of the swipe that probably follows.
    private var early: Shoot?
    /// Focus reports are echoes of our own request until this passes.
    private var quietUntil = Date.distantPast
    private var gesture: Gesture?
    private var overviewOpen = false
    private var suspended = false
    private var arrangeScheduled = false
    private var displays = Displays.current
    /// An app brought forward from outside while the overview was open.
    private var leavingFor: pid_t?

    private enum Gesture { case columns(from: CGFloat), workspaces(from: Double), overview(from: Double), pan(from: CGFloat) }

    private var area: CGRect { stage.area }
    /// Asked once: it takes milliseconds, and the answer only changes for a fresh copy of the app.
    private let hasPictures = CGPreflightScreenCaptureAccess()
    private var canAnimate: Bool { hasPictures && Config.now.animates }

    init() {
        stage = Stage(screen: NSScreen.screens[0])
        wireStage()
    }

    // MARK: Starting and stopping

    func start(restoring saved: World?) {
        if let saved { world = saved }
        // Apps change; whichever still refuse a size will say so again.
        world.minWidths = [:]
        world.maxWidths = nil
        world.minHeights = nil
        world.setCount(Config.workspaceCount, area: area)
        world.refit(area: area)
        suspended = SkyLight.inFullscreenSpace
        border.onPopovers = { [weak self] in self?.watchWindows() }
        SkyLight.startWatching(moved: { [weak self] in self?.moved($0) }, cameOrWent: { [weak self] in self?.findPopovers() })
        watchWorkspace()
        // Dozens of background agents never show a window. They're picked up if they ever come to the front.
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let owners = Set(onScreen.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular || owners.contains(app.processIdentifier) { add(app) }
        trackpad.onEvent = { [weak self] in self?.handle($0) }
        trackpad.use(Config.now)
        trackpad.start()
        // After a drag or a resize by hand, put tiled windows back in line. Also catches closes an app never reported.
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.mouseReleased() }
        // Windows saved last time but gone since are dropped once every app has had a chance to answer.
        dropMissingSoon()
    }

    /// Brings every window back on screen so nothing is stranded when we quit.
    func stop() {
        World.save(world, atOnce: true)
        border.show(on: nil)
        let done = DispatchGroup()
        for (app, ids) in Dictionary(grouping: windows.keys, by: { windows[$0]!.app.pid }) {
            let frames = ids.compactMap { id -> (WindowID, CGRect, Bool)? in
                guard var f = placed[id] else { return nil }
                f.origin = windows[id]!.floatFrame.isEmpty || isTiled(id) ? area.origin : windows[id]!.floatFrame.origin
                return (id, f, false)
            }
            done.enter()
            apps[app]?.place(frames.map { (id: $0.0, frame: $0.1, resizes: $0.2) }, sized: { _ in }, finished: { done.leave() })
        }
        // Hidden apps too: their windows would come back at the edge they were parked on.
        for (id, (window, frame)) in away {
            guard var f = frame, isParked(f) else { continue }
            f.origin = isParked(window.floatFrame) ? area.origin : window.floatFrame.origin
            done.enter()
            window.app.place([(id: id, frame: f, resizes: false)], sized: { _ in }, finished: { done.leave() })
        }
        _ = done.wait(timeout: .now() + 2)
    }

    private func isParked(_ frame: CGRect) -> Bool {
        let shown = frame.intersection(displays.main)
        return shown.width <= 1 || shown.height <= 1
    }

    private func watchWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        func on(_ name: NSNotification.Name, _ body: @escaping (NSRunningApplication?) -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { body($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) }
        }
        on(NSWorkspace.didLaunchApplicationNotification) { [weak self] in if let app = $0, app.activationPolicy == .regular { self?.add(app) } }
        on(NSWorkspace.didTerminateApplicationNotification) { [weak self] in if let app = $0 { self?.remove(app.processIdentifier) } }
        on(NSWorkspace.didActivateApplicationNotification) { [weak self] in
            guard let self, let app = $0 else { return }
            guard AXIsProcessTrusted() else { return self.lock() }
            if self.apps[app.processIdentifier] == nil { self.add(app) }
            if self.overviewOpen { self.leave(for: app.processIdentifier) }
            self.apps[app.processIdentifier]?.refresh()
            self.apps[app.processIdentifier]?.readFocus()
        }
        // Menu bar apps quit without a notification.
        quits = NSWorkspace.shared.observe(\.runningApplications, options: .old) { [weak self] _, change in
            guard change.kind == .removal, let gone = change.oldValue?.map(\.processIdentifier) else { return }
            DispatchQueue.main.async { gone.forEach { self?.remove($0) } }
        }
        on(NSWorkspace.activeSpaceDidChangeNotification) { [weak self] _ in self?.spaceChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenChanged() }
        }
    }

    /// Without Accessibility no window would move, and every refusal would look like a size limit.
    private func lock() {
        guard !locked else { return }
        locked = true
        World.save(world, atOnce: true)
        spaceChanged()
        onLocked()
    }

    /// Someone switched to another app from the overview. Its window closes the overview as it reports in; an app
    /// without one we know can't, and has the keyboard already.
    private func leave(for pid: pid_t) {
        leavingFor = pid
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.leavingFor == pid, self.overviewOpen else { return }
            self.setOverview(false, focuses: false)
        }
    }

    private func add(_ running: NSRunningApplication) {
        let pid = running.processIdentifier
        guard running.activationPolicy != .prohibited, pid != getpid(), apps[pid] == nil,
              running.bundleIdentifier != "com.apple.loginwindow",
              Trial.allows(running) else { return }
        let app = AppAX(running)
        app.onWindows = { [weak self, unowned app] in self?.update(app, $0) }
        app.onClosed = { [weak self] in self?.closed($0) }
        app.onAway = { [weak self] in self?.forget($0, forNow: true) }
        app.onFocus = { [weak self, unowned app] in self?.focusReported($0, by: app.pid) }
        apps[pid] = app
        app.refresh(retries: 20)
    }

    private func remove(_ pid: pid_t) {
        guard let app = apps.removeValue(forKey: pid) else { return }
        app.stop()
        let gone = windows.filter { $0.value.app === app }.map(\.key) + away.filter { $0.value.window.app === app }.map(\.key)
        forget(gone)
    }

    private func spaceChanged() {
        suspended = locked || SkyLight.inFullscreenSpace
        if suspended {
            border.show(on: nil)
            // The end of a swipe in progress won't be heard.
            gesture = nil
            overviewOpen = false
            if stage.isUp { stage.follow(world, floats: floats, sizes: sizes, overviewOpen: false) }
            return
        }
        apps.values.forEach { $0.refresh() }
        dropMissingSoon()
        // Whatever changed meanwhile was only written down.
        arrange()
        checkSoon()
        updateBorder()
        if let front = NSWorkspace.shared.frontmostApplication { apps[front.processIdentifier]?.readFocus() }
    }

    private func screenChanged() {
        guard let screen = NSScreen.screens.first else { return }
        let before = displays
        displays = .current
        if terminalExists { terminal.refit(on: screen) }
        if screen.frame != stage.screen.frame {
            rebuildStage(on: screen)
            pullFloatsIn()
            return arrange()
        }
        // The Dock or the menu bar changed size, or came or went.
        if stage.fitAround(screen) {
            world.refit(area: area)
            arrange()
        }
        guard displays != before else { return }
        // macOS shuffles windows about when a display comes or goes. Put them back once it's done.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.placed = [:]
            self?.arrange()
        }
    }

    private func rebuildStage(on screen: NSScreen) {
        overviewOpen = false
        gesture = nil
        stage.discard()
        stage = Stage(screen: screen)
        wireStage()
        placed = [:]
        world.refit(area: area)
        arrange()
    }

    /// Floating windows keep to the display there is now.
    private func pullFloatsIn() {
        func fit(_ f: CGRect) -> CGRect {
            let size = CGSize(width: min(f.width, area.width), height: min(f.height, area.height))
            return CGRect(x: min(max(f.minX, area.minX), area.maxX - size.width), y: min(max(f.minY, area.minY), area.maxY - size.height), width: size.width, height: size.height)
        }
        for id in windows.keys { windows[id]!.floatFrame = fit(windows[id]!.floatFrame) }
        for id in away.keys { away[id]!.window.floatFrame = fit(away[id]!.window.floatFrame) }
    }

    // MARK: Settings

    /// Applies whatever changed since `old`, right away.
    func settingsChanged(from old: Settings) {
        let new = Config.now
        trackpad.use(new)
        if terminalExists { terminal.look = Manager.terminalLook }
        if new.overviewBlur != old.overviewBlur { stage.refreshWallpaper() }
        if new.workspaceCount != old.workspaceCount {
            world.setCount(new.workspaceCount, area: area)
            rebuildStage(on: stage.screen)
            onChange()
        }
        if new.rules != old.rules { applyRules(from: old) }
        // A slider sends a value every frame; the windows only need to keep up a dozen times a second.
        if new.gap != old.gap || new.topGap != old.topGap, !arrangeScheduled {
            arrangeScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [self] in
                arrangeScheduled = false
                world.refit(area: area)
                arrange()
            }
        }
        border.refresh()
        updateBorder()
    }

    private static var terminalLook: DropTerminal.Look {
        // The panel starts a touch above the windows, close under the menu bar.
        .init(width: Config.now.terminalWidth, height: Config.now.terminalHeight, tint: Config.now.terminalTint, top: max(0, Config.topGap - 3))
    }

    /// Moves open windows whose rule is new or different.
    private func applyRules(from old: Settings) {
        let area = area
        // Worked out first: once the edit runs, the world can't be read.
        let moves = windows.compactMap { id, window -> (id: WindowID, toggles: Bool, workspace: Int?)? in
            guard let rule = rule(for: window.app, title: window.title), rule != self.rule(for: window.app, title: window.title, in: old) else { return nil }
            return (id, rule.floats == isTiled(id), rule.workspace)
        }
        guard !moves.isEmpty else { return }
        change(focuses: false) { world in
            let shown = world.active, focused = world.focused
            for move in moves {
                if move.toggles { world.toggleFloating(move.id, area: area) }
                if let w = move.workspace { world.send(move.id, to: min(w, world.workspaces.count) - 1, area: area) }
            }
            if let focused, world.workspace(of: focused) == shown { world.focus(focused, area: area) }
            world.active = shown
        }
    }

    /// Gives every open window the width new ones get.
    func applyWidthToAll() {
        let area = area
        change { $0.setAllWidths(Config.newColumnWidth, area: area) }
    }

    /// Gives the keyboard back after one of our own windows closes.
    func returnFocus() { focusWindow() }

    // MARK: Windows coming and going

    private func rule(for app: AppAX, title: String, in settings: Settings = Config.now) -> Settings.Rule? {
        settings.rule(bundle: app.bundle, appName: app.name, title: title)
    }

    private func update(_ app: AppAX, _ infos: [WindowInfo]) {
        guard apps[app.pid] === app, !suspended else { return }
        var fresh = infos.filter { windows[$0.id] == nil }
        for info in infos where windows[info.id] != nil { windows[info.id]!.title = info.title }

        // A native tab switch swaps one window for another in the same place: the new one takes over the spot.
        let listed = Set(infos.map(\.id))
        for old in windows.filter({ $0.value.app === app && !listed.contains($0.key) }).map(\.key) {
            guard var frame = placed[old] else { continue }
            if let size = taken[old] { frame.size = size }
            guard let i = fresh.firstIndex(where: { $0.frame.isNear(frame) }) else { continue }
            let new = fresh.remove(at: i)
            windows[old] = nil
            windows[new.id] = Managed(app: app, title: new.title, floatFrame: new.frame)
            world.replace(old, with: new.id)
            placed[new.id] = placed.removeValue(forKey: old)
            taken[new.id] = taken.removeValue(forKey: old)
            smallest[new.id] = smallest.removeValue(forKey: old)
            misses[old] = nil
            updateBorder()
            onChange()
        }

        // Windows on other displays are left to macOS until they're moved over.
        fresh.removeAll { displays.isElsewhere($0.frame) }
        for info in fresh.sorted(by: { world.returnOrder($0.id) < world.returnOrder($1.id) }) {
            // One that was parked when it went away still remembers where it belongs.
            windows[info.id] = Managed(app: app, title: info.title, floatFrame: away.removeValue(forKey: info.id)?.window.floatFrame ?? info.frame)
            placed[info.id] = info.frame
            // Restored from last time: it already has its place.
            if world.place(of: info.id) != nil {
                arrange()
                updateBorder()
                onChange()
                continue
            }
            let rule = rule(for: app, title: info.title)
            let floats = rule?.floats ?? !info.tiles
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid
            let area = area
            change(show: front) { if $0.bringBack(info.id, focus: front && info.id == fresh.first?.id, area: area) { return }; $0.insert(info.id, workspace: rule?.workspace.map { min($0, Config.workspaceCount) - 1 } ?? $0.active, floats: floats, focus: front, area: area) }
        }
    }

    private func closed(_ id: WindowID) { forget([id]) }

    private func forget(_ ids: [WindowID], forNow: Bool = false) {
        let known = ids.filter { windows[$0] != nil }
        if !forNow {
            ids.forEach { away[$0] = nil }
            // Closed while it was away: nothing to see, but its spot isn't needed any more.
            ids.filter { windows[$0] == nil && world.place(of: $0) == nil }.forEach { world.forget($0, area: area) }
        }
        guard !known.isEmpty else { return }
        if forNow { known.forEach { away[$0] = (windows[$0]!, placed[$0]) } }
        known.forEach { windows[$0] = nil; placed[$0] = nil; taken[$0] = nil; smallest[$0] = nil; misses[$0] = nil }
        let area = area
        // From the right, so each one's column number still counts everything to its left.
        let order = known.sorted { (self.world.workspaces.flatMap(\.windows).firstIndex(of: $0) ?? 0) > (self.world.workspaces.flatMap(\.windows).firstIndex(of: $1) ?? 0) }
        // Someone busy in fullscreen or on another display keeps the keyboard.
        change(focuses: !outside && !suspended) { world in order.forEach { forNow ? world.setAside($0, area: area) : world.forget($0, area: area) } }
    }

    private func dropMissingSoon() {
        for (wait, patient) in [(3.0, true), (15, false)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.dropMissing(patient: patient) }
        }
    }

    /// Clears out windows nobody reported. `patient` leaves out those still on screen, whose app may just be busy.
    private func dropMissing(patient: Bool) {
        guard !suspended else { return }
        var alive: Set<WindowID> = [], onScreen: Set<WindowID> = []
        for window in CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let id = window[kCGWindowNumber as String] as? WindowID else { continue }
            alive.insert(id)
            if window[kCGWindowIsOnscreen as String] as? Bool == true { onScreen.insert(id) }
        }
        forget(windows.keys.filter { !alive.contains($0) })
        let strangers = world.workspaces.flatMap(\.windows).filter { windows[$0] == nil && !(patient && onScreen.contains($0)) }
        guard !strangers.isEmpty else { return }
        let area = area, hidden = alive.subtracting(onScreen)
        change(focuses: false) { world in
            // Hidden or minimised ones may still come back.
            strangers.reversed().forEach { hidden.contains($0) ? world.setAside($0, area: area) : world.forget($0, area: area) }
        }
    }

    // MARK: Changing the layout

    /// Every change goes through here. If nothing on screen would move it applies at once; otherwise the stage goes
    /// up first, showing things as they are, and then everything glides to where it now belongs.
    private func change(show: Bool = true, fling: Stage.Fling? = nil, focuses: Bool = true, _ edit: @escaping (inout World) -> Void) {
        if raising { waiting.append { [weak self] in self?.change(show: show, fling: fling, focuses: focuses, edit) }; return }
        if stage.isUp { apply(edit, fling: fling, focuses: focuses); return }
        var next = world
        edit(&next)
        guard show, canAnimate, !suspended, visible(next) != visible(world) else { apply(edit, fling: nil, focuses: focuses); return }
        raiseStage(for: Set(visible(world).keys).union(visible(next).keys)) { [weak self] in self?.apply(edit, fling: fling, focuses: focuses) }
    }

    private func apply(_ edit: (inout World) -> Void, fling: Stage.Fling?, focuses: Bool) {
        let before = world
        edit(&world)
        if stage.isUp { stage.follow(world, floats: floats, sizes: sizes, overviewOpen: overviewOpen, fling: fling) }
        // In the overview the real windows wait: they move once, when it closes.
        if !overviewOpen {
            arrange()
            if focuses, world.focused != before.focused || world.active != before.active { focusWindow() }
        }
        if stage.isUp { photographMissing() }
        updateBorder()
        if world != before { onChange(); World.save(world) }
    }

    private func raiseStage(for ids: Set<WindowID>, then ready: @escaping () -> Void) {
        raising = true
        let shoot = early.flatMap { $0.covers(ids) ? $0 : nil } ?? Shoot(ids, by: stage)
        early = nil
        shoot.whenReady { [weak self] images in
            guard let self else { return }
            self.raising = false
            self.stage.show(self.world, floats: self.floats, sizes: self.sizes, images: images)
            ready()
            let waiting = self.waiting
            self.waiting = []
            waiting.forEach { $0() }
        }
    }

    /// Windows that come into view after the stage went up still need their pictures. The overview shows them
    /// small, so it gets by with a quarter of the pixels.
    private func photographMissing(_ ids: Set<WindowID>? = nil) {
        var full = !overviewOpen
        if case .overview = gesture { full = false }
        let wanted = ids ?? (full ? Set(visible(world).keys) : Set(windows.keys))
        stage.addPictures(of: wanted.filter { !stage.hasPicture(of: $0, full: full) }, full: full)
    }

    private var floats: [WindowID: CGRect] {
        windows.filter { !isTiled($0.key) }.mapValues(\.floatFrame)
    }

    /// What tiles really measure, where that isn't quite what they were given.
    private var sizes: [WindowID: CGSize] {
        taken.filter { id, size in placed[id].map { $0.size != size && $0.width >= size.width && $0.height >= size.height } ?? false && isTiled(id) }
    }

    private func isTiled(_ id: WindowID) -> Bool {
        if case .tiled = world.place(of: id) { true } else { false }
    }

    // MARK: Placing real windows

    /// Where every window goes.
    private func frames(_ world: World, parksSpill: Bool = true) -> [WindowID: CGRect] {
        var out: [WindowID: CGRect] = [:]
        for w in world.workspaces.indices {
            let ws = world.workspaces[w]
            for (id, strip) in world.stripFrames(w, area: area) {
                var f = strip.offsetBy(dx: area.minX - ws.viewX, dy: area.minY)
                if w != world.active || f.maxX <= 1 || f.minX >= displays.main.width - 1 || (parksSpill && displays.isElsewhere(f)) {
                    // One that lies mostly on the next display would be shown there instead of here.
                    f = displays.park(f)
                }
                out[id] = f
            }
            for id in ws.floating {
                guard var f = windows[id]?.floatFrame else { continue }
                if w != world.active { f = displays.park(f) }
                out[id] = f
            }
        }
        return out
    }

    private func visible(_ world: World) -> [WindowID: CGRect] {
        let width = stage.screen.frame.width
        return frames(world, parksSpill: false).filter { $0.value.maxX > 1 && $0.value.minX < width - 1 && $0.value.minY < displays.main.maxY - 1 }
    }

    private func arrange() {
        guard !suspended else { return }
        var work: [pid_t: [(id: WindowID, frame: CGRect, resizes: Bool)]] = [:]
        for (id, frame) in frames(world) {
            guard let window = windows[id], placed[id] != frame else { continue }
            let resizes = placed[id]?.size != frame.size
            placed[id] = frame
            if resizes { taken[id] = nil }
            work[window.app.pid, default: []].append((id, frame, resizes))
        }
        for (pid, frames) in work {
            placing[pid, default: 0] += 1
            let resized = Set(frames.filter(\.resizes).map(\.id))
            apps[pid]?.place(frames, sized: { [weak self] sizes in self?.taken.merge(sizes) { $1 } },
                             finished: { [weak self] in DispatchQueue.main.async { self?.placementFinished(resized, by: pid) } })
        }
    }

    private func placementFinished(_ resized: Set<WindowID>, by pid: pid_t) {
        placing[pid] = placing[pid].flatMap { $0 > 1 ? $0 - 1 : nil }
        // The real window has its new size; show it as soon as the app has drawn itself, which takes a moment.
        if stage.isUp, !overviewOpen {
            let shown = resized.intersection(visible(world).keys)
            for delay in shown.isEmpty ? [] : [0, 0.04, 0.09, 0.16] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.stage.isUp, !self.overviewOpen else { return }
                    self.stage.addPictures(of: shown, full: true)
                }
            }
        }
        followBorder()
        checkSoon()
    }

    /// Compares the real windows with the layout, a moment after anything moved. Apps resize late, miss a request while
    /// they're busy, put their own windows back where they remember them, or refuse a size. Left alone, any of that has
    /// windows lying on top of each other, or gaps between them.
    private func checkSoon(after delay: Double = 0.2) {
        check?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkPlaces() }
        check = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func checkPlaces() {
        guard !suspended, !overviewOpen else { return }
        // Mid-drag, or still placing: look again afterwards.
        guard gesture == nil, NSEvent.pressedMouseButtons == 0 else { return checkSoon() }
        let now = CACurrentMediaTime()
        var next: Double?, minWidths: [WindowID: CGFloat] = [:], minHeights: [WindowID: CGFloat] = [:], maxWidths: [WindowID: CGFloat] = [:]
        for (id, want) in placed where isTiled(id) {
            // An app that is still busy with its last request is asked again later, without holding up the others.
            if let app = windows[id]?.app.pid, placing[app] != nil { next = min(next ?? .infinity, 0.2); continue }
            // A window as big as the screen is on its way in or out of fullscreen.
            guard let real = SkyLight.bounds(id), real.size != stage.screen.frame.size else { continue }
            taken[id] = real.size
            let seen = CGSize(width: min(smallest[id]?.width ?? .infinity, real.width), height: min(smallest[id]?.height ?? .infinity, real.height))
            smallest[id] = seen
            // It can be smaller after all; it was only slow.
            if world.minWidths[id].map({ real.width < $0 - 1 }) == true { world.minWidths[id] = nil }
            if world.minHeights?[id].map({ real.height < $0 - 1 }) == true { world.minHeights?[id] = nil }
            let wide = real.width > want.width + 1, tall = real.height > want.height + 1 && want.height < area.height - 1
            // Rounding to whole characters explains a little missing, not more.
            let small = real.width < want.width - 40 || real.height < want.height - 40
            let astray = abs(real.minX - want.minX) > 2 || abs(real.minY - want.minY) > 2
            guard wide || tall || small || astray else { misses[id] = nil; continue }

            var miss = misses[id].flatMap { $0.want == want && now - $0.last < 10 ? $0 : nil } ?? Miss(want: want)
            // Asked again after 0.2, 0.4 and 0.8 seconds, then left alone for a while: some apps will always fight back.
            let wait = miss.count == 0 ? 0 : miss.last + 0.2 * pow(2, Double(miss.count - 1)) - now
            guard wait < 0.02 else { next = min(next ?? .infinity, wait); continue }
            // Never seen any smaller, so this is its minimum. Otherwise it only counts once asking has got us nowhere.
            let gaveUp = miss.count >= 4, refused = miss.count >= 3
            if wide, refused || real.width <= seen.width + 1 && miss.count > 0 { minWidths[id] = real.width }
            // A wrong height breaks up a stack, so slow apps get one more try.
            if tall, refused || real.height <= seen.height + 1 && miss.count > 1 { minHeights[id] = real.height }
            // A slow app looks just like one that can't grow, so this always takes the full three tries.
            if refused, real.width < want.width - 40 { maxWidths[id] = real.width }
            guard !gaveUp else { continue }
            miss.count += 1
            miss.last = now
            placed[id] = nil
            misses[id] = miss
            next = min(next ?? .infinity, 0.2 * pow(2, Double(miss.count - 1)))
        }
        if !minWidths.isEmpty || !minHeights.isEmpty || !maxWidths.isEmpty {
            let area = area
            change { world in
                world.minWidths.merge(minWidths) { $1 }
                world.maxWidths = (world.maxWidths ?? [:]).merging(maxWidths) { $1 }
                world.minHeights = (world.minHeights ?? [:]).merging(minHeights) { $1 }
                world.refit(area: area)
            }
        }
        arrange()
        if let next { checkSoon(after: next) }
    }

    private func moved(_ id: WindowID) {
        if id == border.target || border.popovers.contains(id) { followBorder() }
        guard placed[id] != nil else { return }
        if isTiled(id) { return checkSoon() }
        // A floating window that grew or shrank by itself.
        guard let app = windows[id]?.app.pid, placing[app] == nil, !stage.isUp, !suspended, world.workspace(of: id) == world.active, let now = SkyLight.bounds(id),
              now.size != placed[id]?.size, !isParked(now), !displays.isElsewhere(now) else { return }
        windows[id]?.floatFrame = now
        placed[id] = now
    }

    private func mouseReleased() {
        // Something may have been dragged across from another display.
        let leaving = world.focused.flatMap { SkyLight.bounds($0) }.map(displays.isElsewhere) ?? false
        if !displays.others.isEmpty, !leaving, let front = NSWorkspace.shared.frontmostApplication { apps[front.processIdentifier]?.refresh() }
        guard !stage.isUp, !suspended, let id = world.focused, let now = SkyLight.bounds(id), var was = placed[id] else { return }
        if let size = taken[id] { was.size = size }
        guard !now.isNear(was) else { return }
        if displays.isElsewhere(now) {
            outside = true
            return forget([id])
        }
        guard isTiled(id) else {
            windows[id]?.floatFrame = now
            placed[id] = now
            return
        }
        placed[id] = nil
        let resized = abs(now.width - was.width) > 2, area = area
        change { world in
            guard resized, case let .tiled(w, c, _) = world.place(of: id) else { return }
            world.minWidths[id] = nil
            world.maxWidths?[id] = nil
            world.minHeights?[id] = nil
            world.workspaces[w].columns[c].width = min(max((now.width + Config.gap) / (area.width + Config.gap), 0.1), 1)
            world.reveal(w, area: area)
        }
    }

    // MARK: Focus

    private func focusWindow() {
        outside = false
        quietUntil = Date().addingTimeInterval(0.35)
        if let id = world.focused, let window = windows[id] {
            window.app.focus(id)
        } else {
            // An empty workspace: take the keyboard so typing doesn't land in a window you can't see.
            SkyLight.focusNothing()
        }
        // A click during the quiet spell would have been missed, so look once when it ends.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, Date() >= self.quietUntil, let front = NSWorkspace.shared.frontmostApplication else { return }
            self.apps[front.processIdentifier]?.readFocus()
        }
    }

    private func focusReported(_ id: WindowID, by pid: pid_t) {
        // Apps in the background have a focused window too. Only the one in front has the keyboard.
        guard pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        outside = windows[id] == nil
        if overviewOpen, let window = windows[id], window.app.pid == leavingFor {
            leavingFor = nil
            let area = area
            change { $0.focus(id, area: area) }
            setOverview(false)
            return
        }
        guard Date() >= quietUntil, gesture == nil, !overviewOpen, !suspended, windows[id] != nil else { return }
        guard id != world.focused || world.workspace(of: id) != world.active else { updateBorder(); return }
        let area = area
        change { $0.focus(id, area: area) }
    }

    /// While the pictures cover it, nobody sees the real ring, and moving it would hold up the next frame.
    private var showsRealBorder: Bool { !stage.isUp || stage.isLeaving }

    /// Each call replaces the last one's list.
    private func watchWindows() {
        SkyLight.watch(Array(border.popovers.union(windows.keys)))
    }

    /// The news that a window appeared can arrive before the window server lists it, so look a few times.
    private func findPopovers() {
        for delay in [0, 0.03, 0.1, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.showsRealBorder else { return }
                self.border.findPopovers()
            }
        }
    }

    private func followBorder() {
        if showsRealBorder { border.follow() }
    }

    private func updateBorder() {
        guard showsRealBorder else { return }
        border.show(on: suspended || !Config.now.showsBorder ? nil : world.focused.flatMap { windows[$0] == nil ? nil : $0 })
    }

    // MARK: Keys and the bar

    func perform(_ command: Command) {
        let area = area
        switch command {
        case .terminal:
            terminal.toggle(on: stage.screen)
            onTrick(.terminal)
        case .overview: setOverview(!overviewOpen)
        case let .workspace(w): change { $0.active = min(w, $0.workspaces.count - 1) }
        case .nextWorkspace: change { $0.switchWorkspace(by: 1) }
        case .previousWorkspace: change { $0.switchWorkspace(by: -1) }
        case .focusLeft: change { $0.focusColumn(by: -1, area: area) }
        case .focusRight: change { $0.focusColumn(by: 1, area: area) }
        case .focusUp: change { $0.focusRowOrWorkspace(by: -1) }
        case .focusDown: change { $0.focusRowOrWorkspace(by: 1) }
        case let .send(w): change { world in world.focused.map { world.send($0, to: w, area: area) } }
        case .sendUp: change { world in world.focused.map { world.send($0, to: world.workspace(world.active, movedBy: -1), area: area) } }
        case .center: change { $0.centerColumn(area: area) }
        case .cycleWidth: change { $0.cycleWidth(area: area) }
        case .toggleFloating: toggleFloating()
        }
    }

    private func toggleFloating() {
        guard let id = world.focused else { return }
        // Lifting a tile out makes it a centred window at two thirds of the space.
        if isTiled(id) {
            let size = CGSize(width: (area.width * 0.66).rounded(), height: (area.height * 0.76).rounded())
            windows[id]?.floatFrame = CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        }
        let area = area
        change { $0.toggleFloating(id, area: area) }
    }

    func focus(window id: WindowID) {
        let area = area
        change { $0.focus(id, area: area) }
    }

    // MARK: Overview

    private func wireStage() {
        stage.onPick = { [weak self] id, w in
            guard let self else { return }
            let area = self.area
            self.change { if let id { $0.focus(id, area: area) } else { $0.active = w } }
            self.setOverview(false)
        }
        stage.onDrop = { [weak self] id, drop in
            guard let self else { return }
            let area = self.area
            self.change { $0.move(id, to: drop, area: area) }
        }
        stage.onKey = { [weak self] event in self?.overviewKey(event) }
        // Apps may have moved late, and the ring has to be in place as the pictures go.
        stage.onLeaving = { [weak self] in self?.updateBorder() }
        stage.onHidden = { [weak self] in self?.updateBorder() }
    }

    private func overviewKey(_ event: NSEvent) {
        switch event.specialKey {
        case .leftArrow: perform(.focusLeft)
        case .rightArrow: perform(.focusRight)
        case .upArrow: perform(.focusUp)
        case .downArrow: perform(.focusDown)
        case .carriageReturn, .enter: setOverview(false)
        default: if event.keyCode == 53 { setOverview(false) }
        }
    }

    private func setOverview(_ open: Bool, velocity: Double? = nil, focuses: Bool = true) {
        guard !suspended, hasPictures else { return }
        if raising { waiting.append { [weak self] in self?.setOverview(open, velocity: velocity, focuses: focuses) }; return }
        let settle = { [weak self] in
            guard let self else { return }
            self.overviewOpen = open
            self.leavingFor = nil
            if open { self.onTrick(.overview) }
            self.stage.follow(self.world, floats: self.floats, sizes: self.sizes, overviewOpen: open, fling: velocity.map { .zoom($0) })
            if open {
                self.photographMissing()
            } else {
                // Fresh ones: the pictures from before it opened may be minutes old.
                self.stage.addPictures(of: Set(self.visible(self.world).keys), full: true)
                self.arrange()
                if focuses { self.focusWindow() }
                self.updateBorder()
            }
        }
        if stage.isUp { settle() } else if open { raiseStage(for: Set(visible(world).keys), then: settle) }
    }

    // MARK: Trackpad

    private var travel = 0.0
    /// Natural swipes move the windows with your fingers. The overview always opens upwards.
    private var direction: Double {
        if case .overview = gesture { return 1 }
        return Config.now.naturalSwipes ? 1 : -1
    }

    func handle(_ event: SwipeRecognizer.Event) {
        guard !suspended, Config.now.swipes else { return }
        switch event {
        case .prepare:
            if canAnimate, !stage.isUp, !raising { prepare() }
        case let .began(fingers, axis):
            travel = 0
            if fingers == Config.now.overviewFingers {
                // A late fourth finger: what the first three had started moving goes back while the overview opens.
                if gesture != nil, stage.isUp { stage.follow(world, floats: floats, sizes: sizes, overviewOpen: overviewOpen) }
                begin(.overview(from: stage.isUp ? stage.zoomLevel : 0))
            } else if overviewOpen {
                if axis == .horizontal { begin(.pan(from: stage.beginPan())) }
            } else {
                begin(axis == .horizontal ? .columns(from: stage.isUp ? stage.viewX : world.workspaces[world.active].viewX)
                      : .workspaces(from: stage.isUp ? stage.rowOffset : 0))
            }
        case let .moved(t):
            travel = t * direction
            track()
        case let .ended(velocity):
            finish(velocity: velocity * direction)
        }
    }

    /// Takes pictures ahead of the swipe that may follow, and lets go of them if it doesn't.
    private func prepare() {
        let shoot = Shoot(Set(visible(world).keys), by: stage)
        early = shoot
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.early === shoot else { return }
            self.early = nil
            self.stage.letGoWhenIdle()
        }
    }

    private func begin(_ g: Gesture) {
        gesture = g
        // A swipe during a transition grabs it mid-flight; otherwise the pictures go up as soon as they're ready.
        if stage.isUp { photographMissing(neighbours(of: g)); return }
        let wanted = if case .overview = g { hasPictures } else { canAnimate }
        guard wanted, !raising else { return }
        raiseStage(for: Set(visible(world).keys)) { [weak self] in
            guard let self else { return }
            self.track()
            // A fourth finger may have turned it into the overview meanwhile.
            self.photographMissing(self.neighbours(of: self.gesture ?? g))
        }
    }

    /// Everything this swipe could bring into view.
    private func neighbours(of g: Gesture) -> Set<WindowID> {
        switch g {
        case .overview, .pan: return Set(windows.keys)
        case .columns:
            let ws = world.workspaces[world.active]
            let near = ws.columns.indices.filter { abs($0 - ws.focusedColumn) <= 3 }
            return Set(near.flatMap { ws.columns[$0].windows })
        case .workspaces:
            return Set([-1, 1].flatMap { step -> [WindowID] in
                var next = world
                next.switchWorkspace(by: step)
                return Array(visible(next).keys)
            })
        }
    }

    private func track() {
        guard let gesture, stage.isUp else { return }
        switch gesture {
        case let .columns(from): stage.track(viewX: from - travel * area.width / Config.columnTravel)
        case let .workspaces(from): stage.track(row: Double(world.active) + min(max(from + travel / Config.workspaceTravel, -1), 1))
        case let .overview(from): stage.track(zoom: from + travel / Config.overviewTravel)
        case let .pan(from): stage.track(pan: from - travel * area.width / Config.columnTravel)
        }
    }

    /// One swipe, one step, whichever way it was going. `share` is how much of a screen it would have covered; less than
    /// this was a change of mind.
    private static func step(_ share: Double) -> Int { abs(share) < 0.2 ? 0 : share > 0 ? 1 : -1 }

    private func finish(velocity: Double) {
        guard let g = gesture else { return }
        gesture = nil
        // How much further the fingers' speed would have carried things, in seconds of travel.
        let glide = 0.15
        let ahead = travel + velocity * glide
        let area = area
        switch g {
        case .columns:
            let scale = -area.width / Config.columnTravel
            onTrick(.columns)
            let step = Manager.step(ahead * scale / area.width)
            change(fling: .view(velocity * scale)) { $0.swipe(by: step, area: area) }
        case .workspaces:
            onTrick(.workspaces)
            let step = Manager.step(ahead / Config.workspaceTravel)
            change(fling: .row(velocity / Config.workspaceTravel)) { $0.switchWorkspace(by: step) }
        case let .overview(from):
            // Four fingers going up can only mean one thing, so a third of the way is enough either way.
            setOverview(from + ahead / Config.overviewTravel > (overviewOpen ? 0.67 : 0.33), velocity: velocity / Config.overviewTravel)
        case let .pan(from):
            let scale = -area.width / Config.columnTravel
            // A free scroll, not a snap: let it coast further.
            stage.endPan(at: from + (travel + velocity * 2 * glide) * scale, fling: velocity * scale)
        }
    }
}

extension CGRect {
    func isNear(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 3 && abs(minY - other.minY) < 3 && abs(width - other.width) < 3 && abs(height - other.height) < 3
    }
}
