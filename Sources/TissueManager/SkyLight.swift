import AppKit

// The window server's private calls. All of them work with SIP on.

@_silgen_name("SLSMainConnectionID") private func SLSMainConnectionID() -> Int32
@_silgen_name("SLSHWCaptureWindowList") private func SLSHWCaptureWindowList(
    _ cid: Int32, _ windows: UnsafePointer<UInt32>, _ count: Int32, _ options: UInt32) -> Unmanaged<CFArray>?
@_silgen_name("SLSWindowQueryWindows") private func SLSWindowQueryWindows(_ cid: Int32, _ windows: CFArray, _ options: Int32) -> Unmanaged<CFTypeRef>?
@_silgen_name("SLSWindowQueryResultCopyWindows") private func SLSWindowQueryResultCopyWindows(_ query: CFTypeRef) -> Unmanaged<CFTypeRef>?
@_silgen_name("SLSWindowIteratorAdvance") private func SLSWindowIteratorAdvance(_ iterator: CFTypeRef) -> Bool
@_silgen_name("SLSWindowIteratorGetCornerRadii") private func SLSWindowIteratorGetCornerRadii(_ iterator: CFTypeRef, _ index: Int32) -> Unmanaged<CFArray>?
@_silgen_name("SLSGetWindowBounds") private func SLSGetWindowBounds(_ cid: Int32, _ window: UInt32, _ frame: UnsafeMutablePointer<CGRect>) -> CGError
@_silgen_name("SLSCopyAssociatedWindows") private func SLSCopyAssociatedWindows(_ cid: Int32, _ window: UInt32) -> Unmanaged<CFArray>?
@_silgen_name("SLSCopyManagedDisplaySpaces") private func SLSCopyManagedDisplaySpaces(_ cid: Int32) -> Unmanaged<CFArray>?
@_silgen_name("SLSRegisterNotifyProc") private func SLSRegisterNotifyProc(
    _ callback: @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?) -> Void,
    _ event: UInt32, _ context: UnsafeMutableRawPointer?) -> CGError
@_silgen_name("SLSRequestNotificationsForWindows") private func SLSRequestNotificationsForWindows(
    _ cid: Int32, _ windows: UnsafePointer<UInt32>, _ count: Int32) -> CGError

@_silgen_name("_AXUIElementGetWindow") private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
@_silgen_name("GetProcessForPID") private func GetProcessForPID(_ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
@_silgen_name("_SLPSSetFrontProcessWithOptions") private func _SLPSSetFrontProcessWithOptions(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ window: UInt32, _ mode: UInt32) -> CGError
@_silgen_name("SLPSPostEventRecordTo") private func SLPSPostEventRecordTo(
    _ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ bytes: UnsafePointer<UInt8>) -> CGError

enum SkyLight {
    private static let connection = SLSMainConnectionID()

    /// A picture of a window straight from the window server, even when it is parked off screen. About 7ms each,
    /// safe from any thread. The overview asks for half size, a quarter of the memory.
    static func capture(_ id: WindowID, fullResolution: Bool = true) -> CGImage? {
        let bestResolution: UInt32 = 1 << 11, wholeBacking: UInt32 = 1 << 15
        var window = id
        let images = SLSHWCaptureWindowList(connection, &window, 1, wholeBacking | bestResolution)?.takeRetainedValue() as? [CGImage]
        // The window server can halve it too, but then parked windows come back blank.
        return fullResolution ? images?.first : images?.first?.halved()
    }

    static func cornerRadius(_ id: WindowID) -> CGFloat? {
        guard let query = SLSWindowQueryWindows(connection, [NSNumber(value: id)] as CFArray, 0)?.takeRetainedValue(),
              let windows = SLSWindowQueryResultCopyWindows(query)?.takeRetainedValue(), SLSWindowIteratorAdvance(windows),
              let radii = SLSWindowIteratorGetCornerRadii(windows, 0)?.takeRetainedValue() as? [NSNumber] else { return nil }
        return radii.first.map { CGFloat($0.doubleValue) }
    }

    /// The window's frame as the window server has it right now, which is ahead of what accessibility reports.
    static func bounds(_ id: WindowID) -> CGRect? {
        var frame = CGRect.zero
        return SLSGetWindowBounds(connection, id, &frame) == .success ? frame : nil
    }

    /// What an app has attached to this window and is showing in front of it, such as a popover or a sheet.
    static func popovers(of id: WindowID) -> Set<WindowID> {
        let group = SLSCopyAssociatedWindows(connection, id)?.takeRetainedValue() as? [WindowID] ?? []
        guard group.count > 1 else { return [] }
        let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow], id) as? [[String: Any]] ?? []
        let visible = above.filter { $0[kCGWindowAlpha as String] as? Double ?? 1 > 0 }.compactMap { $0[kCGWindowNumber as String] as? WindowID }
        return Set(group).intersection(visible)
    }

    static func isOrdinaryLevel(_ id: WindowID) -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        return info?.first?[kCGWindowLayer as String] as? Int == 0
    }

    /// Whether the main display is showing a native fullscreen app.
    static var inFullscreenSpace: Bool {
        let displays = SLSCopyManagedDisplaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
        let fullscreenType = 4
        // The main display isn't always listed first. "Main" is what it's called when all displays share their Spaces.
        let id = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID())?.takeRetainedValue(), name = id.flatMap { CFUUIDCreateString(nil, $0) as String? }
        let main = displays.first { [name, "Main"].contains($0["Display Identifier"] as? String) } ?? displays.first
        return (main?["Current Space"] as? [String: Any])?["type"] as? Int == fullscreenType
    }

    // MARK: Watching a window move

    private static var onMove: (WindowID) -> Void = { _ in }
    private static var onComeOrGo: () -> Void = {}

    /// Calls back on the main thread: `moved` whenever a watched window moves, resizes or changes order, `cameOrWent`
    /// when any window at all appears or disappears.
    static func startWatching(moved handleMove: @escaping (WindowID) -> Void, cameOrWent: @escaping () -> Void) {
        onMove = handleMove
        onComeOrGo = cameOrWent
        let moved: UInt32 = 806, resized: UInt32 = 807, reordered: UInt32 = 808
        for event in [moved, resized, reordered] {
            _ = SLSRegisterNotifyProc({ _, data, length, _ in
                guard let data, length >= 4 else { return }
                let id = data.load(as: UInt32.self)
                if Thread.isMainThread { SkyLight.onMove(id) } else { DispatchQueue.main.async { SkyLight.onMove(id) } }
            }, event, nil)
        }
        // A popover that closes sends one or the other, depending on how the app takes it away.
        let hidden: UInt32 = 816, joinedSpace: UInt32 = 1325, leftSpace: UInt32 = 1326
        for event in [hidden, joinedSpace, leftSpace] {
            _ = SLSRegisterNotifyProc({ _, _, _, _ in
                if Thread.isMainThread { SkyLight.onComeOrGo() } else { DispatchQueue.main.async { SkyLight.onComeOrGo() } }
            }, event, nil)
        }
    }

    static func watch(_ ids: [WindowID]) {
        _ = SLSRequestNotificationsForWindows(connection, ids, Int32(ids.count))
    }

    // MARK: Focus

    /// Switching apps keeps the window server busy for several frames, and the caller waits for it.
    static let focusing = DispatchQueue(label: "focus", qos: .userInteractive)

    static func windowID(of element: AXUIElement) -> WindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element, &id) == .success && id != 0 ? id : nil
    }

    /// Takes keyboard focus for ourselves. `NSApp.activate()` is only a request, which macOS turns down for an app
    /// that isn't already in front.
    static func focusNothing() { focusing.async(execute: takeFocus) }

    private static func takeFocus() {
        var psn = ProcessSerialNumber()
        guard GetProcessForPID(getpid(), &psn) == noErr else { return }
        let noWindows: UInt32 = 0x400
        _ = _SLPSSetFrontProcessWithOptions(&psn, 0, noWindows)
    }

    /// Brings one window of an app to the front and makes it key, without raising the app's other windows.
    /// The two event records are the press and release of a click aimed at the window, as yabai does it.
    static func focus(_ id: WindowID, pid: pid_t) {
        var psn = ProcessSerialNumber()
        guard GetProcessForPID(pid, &psn) == noErr else { return }
        let userGenerated: UInt32 = 0x200
        _ = _SLPSSetFrontProcessWithOptions(&psn, id, userGenerated)
        for kind: UInt8 in [0x01, 0x02] {
            var record = [UInt8](repeating: 0, count: 0xf8)
            record[0x04] = 0xf8
            record[0x08] = kind
            record[0x3a] = 0x10
            withUnsafeBytes(of: id) { for (i, byte) in $0.enumerated() { record[0x3c + i] = byte } }
            for i in 0x20..<0x30 { record[i] = 0xff }
            _ = SLPSPostEventRecordTo(&psn, record)
        }
    }
}

/// A window's picture, with what is needed to draw it life-size and to carry it on past its edge.
struct Snapshot {
    let image: CGImage
    /// Pixels per point.
    let scale: CGFloat
    let edge: CGColor

    var size: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    init(_ image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        edge = image.edgeColor ?? CGColor(gray: 0.12, alpha: 1)
    }
}

extension CGImage {
    /// The average colour down the right side, just inside the highlight macOS draws around windows.
    fileprivate var edgeColor: CGColor? {
        guard width > 48, let space = colorSpace, let strip = cropping(to: CGRect(x: width - 24, y: height / 8, width: 4, height: height * 3 / 4)),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let p = context.data!.bindMemory(to: UInt8.self, capacity: 4)
        return CGColor(colorSpace: space, components: [CGFloat(p[0]) / 255, CGFloat(p[1]) / 255, CGFloat(p[2]) / 255, 1])
    }

    func halved() -> CGImage? {
        let size = CGRect(x: 0, y: 0, width: width / 2, height: height / 2)
        guard size.width >= 1, size.height >= 1, let space = colorSpace,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return self }
        context.interpolationQuality = .medium
        context.draw(self, in: size)
        return context.makeImage()
    }
}
