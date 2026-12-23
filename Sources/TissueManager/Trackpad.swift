import AppKit
import IOKit

/// Reads raw finger positions from MultitouchSupport and reports swipes on the main thread.
final class Trackpad {
    var onEvent: (SwipeRecognizer.Event) -> Void = { _ in }

    private typealias Device = OpaquePointer
    private typealias Callback = @convention(c) (Device, UnsafeRawPointer?, Int32, Double, Int32) -> Int32

    private struct API {
        let list: @convention(c) () -> Unmanaged<CFArray>?
        let start: @convention(c) (Device, Int32) -> Int32
        let stop: @convention(c) (Device) -> Int32
        let register: @convention(c) (Device, Callback) -> Void
        let unregister: @convention(c) (Device, Callback) -> Void

        init?() {
            guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
                  let list = dlsym(lib, "MTDeviceCreateList"), let start = dlsym(lib, "MTDeviceStart"),
                  let stop = dlsym(lib, "MTDeviceStop"), let register = dlsym(lib, "MTRegisterContactFrameCallback"),
                  let unregister = dlsym(lib, "MTUnregisterContactFrameCallback") else { return nil }
            self.list = unsafeBitCast(list, to: (@convention(c) () -> Unmanaged<CFArray>?).self)
            self.start = unsafeBitCast(start, to: (@convention(c) (Device, Int32) -> Int32).self)
            self.stop = unsafeBitCast(stop, to: (@convention(c) (Device) -> Int32).self)
            self.register = unsafeBitCast(register, to: (@convention(c) (Device, Callback) -> Void).self)
            self.unregister = unsafeBitCast(unregister, to: (@convention(c) (Device, Callback) -> Void).self)
        }
    }

    private static weak var current: Trackpad?
    private let api = API()
    /// Keeps the device references alive while their callbacks are registered.
    private var devices: CFArray?
    private var recognizer = SwipeRecognizer()
    private var arrivals: IONotificationPortRef?

    func start() {
        Trackpad.current = self
        connect()
        // Devices stop reporting across sleep, and a Bluetooth trackpad is a new device each time it connects.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reconnectSoon()
        }
        watchArrivals()
    }

    private func reconnectSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.connect() }
    }

    private func watchArrivals() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        arrivals = port
        IONotificationPortSetDispatchQueue(port, .main)
        var iterator: io_iterator_t = 0
        let callback: IOServiceMatchingCallback = { _, iterator in
            Trackpad.drain(iterator)
            Trackpad.current?.reconnectSoon()
        }
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"), callback, nil, &iterator)
        Trackpad.drain(iterator)
    }

    /// Emptying the iterator is what arms the next notification.
    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    private func connect() {
        guard let api else { return }
        each(devices) { api.unregister($0, Trackpad.contact); _ = api.stop($0) }
        devices = api.list()?.takeRetainedValue()
        each(devices) { api.register($0, Trackpad.contact); _ = api.start($0, 0) }
    }

    private func each(_ list: CFArray?, _ body: (Device) -> Void) {
        guard let list else { return }
        for i in 0..<CFArrayGetCount(list) {
            if let raw = CFArrayGetValueAtIndex(list, i) { body(Device(raw)) }
        }
    }

    /// Runs on the driver's own thread for every trackpad frame; copies out the fingers actually touching.
    private static let contact: Callback = { _, data, count, time, _ in
        let stride = 96, idOffset = 16, stateOffset = 20, xOffset = 32, yOffset = 36, widthOffset = 60
        let palm: Float = 20
        let landing: Int32 = 3, touching: Int32 = 4
        // Pointing and scrolling end here, before anything is copied.
        if let current = Trackpad.current, current.lock.withLock({ current.recognizer.ignores(Int(count)) }) { return 0 }
        var touches: [SwipeRecognizer.Touch] = []
        if let data {
            for i in 0..<Int(count) {
                let touch = data + i * stride
                guard (landing...touching).contains(touch.load(fromByteOffset: stateOffset, as: Int32.self)),
                      touch.load(fromByteOffset: widthOffset, as: Float.self) < palm else { continue }
                touches.append(.init(id: touch.load(fromByteOffset: idOffset, as: Int32.self),
                                     x: Double(touch.load(fromByteOffset: xOffset, as: Float.self)),
                                     y: Double(touch.load(fromByteOffset: yOffset, as: Float.self))))
            }
        }
        Trackpad.current?.receive(touches, at: time)
        return 0
    }

    private let lock = NSLock()

    func use(_ settings: Settings) {
        lock.withLock {
            recognizer.swipeFingers = settings.swipeFingers
            recognizer.overviewFingers = settings.overviewFingers
        }
    }

    private func receive(_ touches: [SwipeRecognizer.Touch], at time: Double) {
        // Recognised here so that plain pointing and scrolling never wake the main thread.
        let events = lock.withLock { recognizer.feed(touches, at: time) }
        guard !events.isEmpty else { return }
        DispatchQueue.main.async { events.forEach(self.onEvent) }
    }
}
