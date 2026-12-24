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
        /// Width and height, in hundredths of a millimetre.
        let measure: (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32)?

        init?() {
            guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
                  let list = dlsym(lib, "MTDeviceCreateList"), let start = dlsym(lib, "MTDeviceStart"),
                  let stop = dlsym(lib, "MTDeviceStop"), let register = dlsym(lib, "MTRegisterContactFrameCallback"),
                  let unregister = dlsym(lib, "MTUnregisterContactFrameCallback") else { return nil }
            self.list = unsafeBitCast(list, to: (@convention(c) () -> Unmanaged<CFArray>?).self)
            self.start = unsafeBitCast(start, to: (@convention(c) (Device, Int32) -> Int32).self)
            self.stop = unsafeBitCast(stop, to: (@convention(c) (Device) -> Int32).self)
            self.register = unsafeBitCast(register, to: (@convention(c) (Device, Callback) -> Void).self)
            measure = dlsym(lib, "MTDeviceGetSensorSurfaceDimensions").map { unsafeBitCast($0, to: (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self) }
            self.unregister = unsafeBitCast(unregister, to: (@convention(c) (Device, Callback) -> Void).self)
        }
    }

    private static weak var current: Trackpad?
    private let api = API()
    /// Keeps the device references alive while their callbacks are registered.
    private var devices: CFArray?
    /// One for each trackpad or mouse, or a finger resting on another would count as part of the swipe.
    private var recognizers: [Device: SwipeRecognizer] = [:]
    private var settings = Settings()
    /// The device a swipe is under way on, and when it was last heard from.
    private var swiping: Device?
    private var heard = 0.0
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
        giveUp()
        lock.withLock { recognizers = [:] }
        devices = api.list()?.takeRetainedValue()
        each(devices) {
            guard !isMouse($0) else { return }
            api.register($0, Trackpad.contact)
            _ = api.start($0, 0)
        }
    }

    /// A Magic Mouse reports touches too, but its surface is longer than it is wide, as no trackpad's is.
    private func isMouse(_ device: Device) -> Bool {
        var width: Int32 = 0, height: Int32 = 0
        guard let measure = api?.measure, measure(device, &width, &height) == 0 else { return false }
        return width < height
    }

    private func each(_ list: CFArray?, _ body: (Device) -> Void) {
        guard let list else { return }
        for i in 0..<CFArrayGetCount(list) {
            if let raw = CFArrayGetValueAtIndex(list, i) { body(Device(raw)) }
        }
    }

    /// Runs on the driver's own thread for every trackpad frame; copies out the fingers actually touching.
    private static let contact: Callback = { device, data, count, time, _ in
        let stride = 96, idOffset = 16, stateOffset = 20, xOffset = 32, yOffset = 36, widthOffset = 60
        let palm: Float = 20
        let landing: Int32 = 3, touching: Int32 = 4
        // Pointing and scrolling end here, before anything is copied.
        if let current = Trackpad.current, current.lock.withLock({ current.recognizers[device]?.ignores(Int(count)) ?? false }) { return 0 }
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
        Trackpad.current?.receive(touches, from: device, at: time)
        return 0
    }

    private let lock = NSLock()

    func use(_ settings: Settings) {
        lock.withLock {
            self.settings = settings
            for device in recognizers.keys { configure(&recognizers[device]!) }
        }
    }

    private func configure(_ recognizer: inout SwipeRecognizer) {
        recognizer.swipeFingers = settings.swipeFingers
        recognizer.overviewFingers = settings.overviewFingers
    }

    /// A trackpad that disconnects or runs flat mid-swipe never reports the fingers lifting.
    private func watch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let quiet = self.lock.withLock({ self.swiping.map { _ in CACurrentMediaTime() - self.heard } }) else { return }
            if quiet > 1.5 { self.giveUp() } else { self.watch() }
        }
    }

    /// Ends a swipe whose device is gone.
    private func giveUp() {
        let device = lock.withLock {
            defer { swiping = nil }
            if let swiping { recognizers[swiping] = nil }
            return swiping
        }
        if device != nil { onEvent(.ended(velocity: 0)) }
    }

    private func receive(_ touches: [SwipeRecognizer.Touch], from device: Device, at time: Double) {
        // Recognised here so that plain pointing and scrolling never wake the main thread.
        let (events, began) = lock.withLock { () -> ([SwipeRecognizer.Event], Bool) in
            if recognizers[device] == nil {
                var new = SwipeRecognizer()
                configure(&new)
                recognizers[device] = new
            }
            let events = recognizers[device]!.feed(touches, at: time)
            // One swipe at a time: whatever another device makes of its fingers meanwhile doesn't count.
            guard swiping == nil || swiping == device else { return ([], false) }
            heard = CACurrentMediaTime()
            var began = false
            for event in events {
                if case .began = event { began = swiping == nil; swiping = device }
                if case .ended = event { swiping = nil }
            }
            return (events, began)
        }
        guard !events.isEmpty else { return }
        DispatchQueue.main.async {
            events.forEach(self.onEvent)
            if began { self.watch() }
        }
    }
}
