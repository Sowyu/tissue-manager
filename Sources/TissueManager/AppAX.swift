import AppKit

/// What accessibility says about one window.
struct WindowInfo {
    let id: WindowID
    let title: String
    let frame: CGRect
    /// An ordinary document window that can take any size; everything else floats.
    let tiles: Bool
}

/// One running app's accessibility connection, on its own thread: a slow or hung app never holds up the others.
final class AppAX {
    let pid: pid_t
    let bundle: String?
    let name: String

    /// Called on the main thread.
    var onWindows: ([WindowInfo]) -> Void = { _ in }
    var onClosed: (WindowID) -> Void = { _ in }
    /// Hidden, minimised or gone fullscreen: out of the way for now, but it will be back.
    var onAway: ([WindowID]) -> Void = { _ in }
    var onFocus: (WindowID) -> Void = { _ in }

    // Everything below is touched only on this app's thread.
    private let app: AXUIElement
    private var elements: [WindowID: AXUIElement] = [:]
    private var observer: AXObserver?
    private var observing = false
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    private static let appEvents = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                                    kAXApplicationHiddenNotification, kAXApplicationShownNotification]
    private static let windowEvents = [kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
                                       kAXWindowDeminiaturizedNotification]

    init(_ running: NSRunningApplication) {
        pid = running.processIdentifier
        bundle = running.bundleIdentifier
        name = running.localizedName ?? ""
        app = AXUIElementCreateApplication(pid)
        // On the system-wide element it goes for every element, windows included; on the app it wouldn't.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            // An empty run loop returns at once; this source keeps it waiting for work.
            var context = CFRunLoopSourceContext()
            CFRunLoopAddSource(runLoop, CFRunLoopSourceCreate(nil, 0, &context), .defaultMode)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "ax.\(name)"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    private func perform(_ work: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }

    func stop() {
        perform { CFRunLoopStop(CFRunLoopGetCurrent()) }
    }

    // MARK: Reading

    /// Lists the app's windows. An app that has just launched may not answer yet, so it is asked again a few times.
    func refresh(retries: Int = 0) {
        perform { [self] in
            guard observe() else {
                if retries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.refresh(retries: retries - 1) } }
                return
            }
            // Hiding an app keeps its windows in the list, but they're gone from the screen.
            guard app.value(kAXHiddenAttribute) as? Bool != true else { return leave(Array(elements.keys)) }
            var infos: [WindowInfo] = []
            for window in app.value(kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                guard let id = SkyLight.windowID(of: window) else { continue }
                if elements[id] != nil, AppAX.isAway(window) { leave([id]); continue }
                guard let info = AppAX.read(window, id: id) else { continue }
                if elements[id] == nil {
                    // Launchers and other pop-up panels sit above ordinary windows and look after themselves.
                    guard SkyLight.isOrdinaryLevel(id) else { continue }
                    elements[id] = window
                    let watched = AppAX.windowEvents.map { AXObserverAddNotification(observer!, window, $0 as CFString, context) }
                    // Closed while we were reading it; nobody would ever tell us.
                    if watched.contains(.invalidUIElement) { elements[id] = nil; continue }
                }
                infos.append(info)
            }
            DispatchQueue.main.async { self.onWindows(infos) }
        }
    }

    private func leave(_ ids: [WindowID]) {
        DispatchQueue.main.async { self.onAway(ids) }
    }

    /// In the Dock, or fullscreen in a Space of its own. It comes back as a new window when that ends.
    private static func isAway(_ window: AXUIElement) -> Bool {
        window.value(kAXMinimizedAttribute) as? Bool == true || window.value("AXFullScreen") as? Bool == true
    }

    func readFocus() {
        perform { [self] in
            guard let window = app.element(kAXFocusedWindowAttribute), let id = SkyLight.windowID(of: window) else { return }
            DispatchQueue.main.async { self.onFocus(id) }
        }
    }

    /// nil for anything that isn't a window to manage right now: minimised, native fullscreen, sheets, popovers.
    private static func read(_ window: AXUIElement, id: WindowID) -> WindowInfo? {
        guard window.value(kAXRoleAttribute) as? String == kAXWindowRole,
              !isAway(window), let frame = window.frame else { return nil }
        let subrole = window.value(kAXSubroleAttribute) as? String
        guard [kAXStandardWindowSubrole, kAXDialogSubrole, kAXFloatingWindowSubrole].contains(subrole) else { return nil }
        guard !isHelper(window, size: frame.size) else { return nil }
        // A window without a zoom button, or with a fixed size, is a dialog, a palette or a settings pane.
        let tiles = subrole == kAXStandardWindowSubrole && window.canSet(kAXSizeAttribute) && window.value(kAXFullScreenButtonAttribute) != nil
        return WindowInfo(id: id, title: window.value(kAXTitleAttribute) as? String ?? "", frame: frame, tiles: tiles)
    }

    /// Apps put up tiny bare windows of their own, for a moment and often see-through, say to drag a piece of text.
    private static func isHelper(_ window: AXUIElement, size: CGSize) -> Bool {
        guard min(size.width, size.height) < 100 else { return false }
        return [kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute].allSatisfy { window.value($0) == nil }
    }

    // MARK: Watching

    private var context: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private func observe() -> Bool {
        if observing { return true }
        if observer == nil {
            let callback: AXObserverCallback = { _, element, event, context in
                Unmanaged<AppAX>.fromOpaque(context!).takeUnretainedValue().handle(event as String, element)
            }
            guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return false }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        let results = AppAX.appEvents.map { AXObserverAddNotification(observer!, app, $0 as CFString, context) }
        observing = results.contains(.success) || results.contains(.notificationAlreadyRegistered)
        return observing
    }

    private func handle(_ event: String, _ element: AXUIElement) {
        switch event {
        case kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification:
            // A destroyed element no longer knows its window id, so look it up by identity.
            guard let id = elements.first(where: { CFEqual($0.value, element) })?.key else { return }
            guard event == kAXUIElementDestroyedNotification else { return leave([id]) }
            elements[id] = nil
            DispatchQueue.main.async { self.onClosed(id) }
        case kAXFocusedWindowChangedNotification:
            refresh()
            readFocus()
        default:
            refresh()
        }
    }

    // MARK: Moving

    /// Places windows and reports the sizes they actually took. Position alone is the fast path; a resize goes
    /// size, position, size, because macOS clips a size that wouldn't fit at the old position. `sized` is called on the
    /// main thread, `finished` on this app's own.
    func place(_ frames: [(id: WindowID, frame: CGRect, resizes: Bool)], sized: @escaping ([WindowID: CGSize]) -> Void, finished: @escaping () -> Void) {
        perform { [self] in
            // Set by assistive tools, this makes apps animate every move we ask for.
            let animates = app.value("AXEnhancedUserInterface") as? Bool == true
            if animates { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
            var sizes: [WindowID: CGSize] = [:]
            for (id, frame, resizes) in frames {
                guard let window = elements[id] else { continue }
                if resizes { window.set(frame.size) }
                window.set(frame.origin)
                if resizes {
                    window.set(frame.size)
                    let now = window.frame
                    sizes[id] = now?.size
                    // Resizing a parked window makes macOS pull it back into view, so it has to be sent out again.
                    if now?.origin != frame.origin { window.set(frame.origin) }
                }
            }
            if animates { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
            if !sizes.isEmpty { DispatchQueue.main.async { sized(sizes) } }
            finished()
        }
    }

    func focus(_ id: WindowID) {
        SkyLight.focusing.async { [self] in
            SkyLight.focus(id, pid: pid)
            perform { [self] in
                guard let window = elements[id] else { return }
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
        }
    }
}

extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, attribute as CFString, &out) == .success ? out : nil
    }

    func element(_ attribute: String) -> AXUIElement? {
        guard let v = value(attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    func canSet(_ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success && settable.boolValue
    }

    var frame: CGRect? {
        guard let p = value(kAXPositionAttribute), let s = value(kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    func set(_ origin: CGPoint) {
        var p = origin
        AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
    }

    func set(_ size: CGSize) {
        var s = size
        AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
    }
}
