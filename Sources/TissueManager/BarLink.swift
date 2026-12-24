import AppKit

/// Feeds a status bar, if there is one, over a socket (the README has the details). A bar gets one line of JSON when it connects and one whenever
/// something it shows has changed; it sends back `workspace 3` or `focus 1234` when you click. Both ends sleep in
/// between: nothing polls, and no helper program runs.
@MainActor
final class BarLink {
    /// What the bar draws.
    struct Update: Encodable {
        struct Workspace: Encodable { let number, windows: Int }
        struct App: Encodable { let bundle: String; let window: WindowID; let focused: Bool }
        let active: Int
        let workspaces: [Workspace]
        /// The apps on the active workspace, one entry each, in the order they sit on the strip.
        let apps: [App]
    }

    /// Posted once the socket is open, so a bar that started first knows to connect.
    private static let ready = Notification.Name("org.anikodev.TissueManager.ready")
    private static let path = URL.applicationSupportDirectory.appending(path: "Tissue Manager/bar.sock").path

    private let manager: Manager
    private var listener: DispatchSourceRead?
    private var bars: [Int32: DispatchSourceRead] = [:]
    private var last = Data()
    private var pending = false

    init(_ manager: Manager) { self.manager = manager }

    func start() {
        signal(SIGPIPE, SIG_IGN)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(BarLink.path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        try? FileManager.default.createDirectory(atPath: (BarLink.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(BarLink.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        // The terminal's shell would inherit these, and a bar never notices we're gone while one is still open.
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        // Only this user may connect.
        guard bound == 0, chmod(BarLink.path, 0o600) == 0, listen(fd, 4) == 0 else { close(fd); return }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.accept(fd) }
        source.resume()
        listener = source
        DistributedNotificationCenter.default().postNotificationName(BarLink.ready, object: nil, userInfo: nil, deliverImmediately: true)
    }

    func stop() {
        if listener != nil { unlink(BarLink.path) }
    }

    /// Sends what the bar shows, once per burst of changes and only if it is different.
    func update() {
        guard !pending, !bars.isEmpty else { return }
        pending = true
        DispatchQueue.main.async { [self] in
            pending = false
            let new = message
            guard new != last else { return }
            last = new
            for fd in bars.keys { send(new, to: fd) }
        }
    }

    private func accept(_ listener: Int32) {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.read(fd) }
        source.setCancelHandler { close(fd) }
        bars[fd] = source
        source.resume()
        last = message
        send(last, to: fd)
    }

    private func send(_ data: Data, to fd: Int32) {
        // A bar too far behind to take one line is stuck; it can connect again.
        if data.withUnsafeBytes({ write(fd, $0.baseAddress!, data.count) }) != data.count { drop(fd) }
    }

    private func drop(_ fd: Int32) { bars.removeValue(forKey: fd)?.cancel() }

    private func read(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 256)
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n < 0, errno == EAGAIN { return }
        guard n > 0 else { drop(fd); return }
        for line in String(decoding: buffer[0..<n], as: UTF8.self).split(separator: "\n") {
            let words = line.split(separator: " ")
            guard words.count == 2, let number = UInt32(words[1]) else { continue }
            switch words[0] {
            case "workspace": if (1...UInt32(Config.workspaceCount)).contains(number) { manager.perform(.workspace(Int(number) - 1)) }
            case "focus": manager.focus(window: number)
            default: break
            }
        }
    }

    private var message: Data {
        ((try? JSONEncoder().encode(BarLink.update(world: manager.world) { [manager] in manager.windows[$0]?.app.bundle })) ?? Data()) + [10]
    }

    nonisolated static func update(world: World, bundle: (WindowID) -> String?) -> Update {
        let shown = world.workspaces[world.active]
        var apps: [Update.App] = []
        for id in shown.windows {
            guard let name = bundle(id) else { continue }
            let app = Update.App(bundle: name, window: id, focused: id == shown.focused)
            // An app with several windows is one icon, which stands for the focused one if it has it.
            if let i = apps.firstIndex(where: { $0.bundle == name }) { if app.focused { apps[i] = app } } else { apps.append(app) }
        }
        return Update(active: world.active + 1, workspaces: world.workspaces.enumerated().map { .init(number: $0 + 1, windows: $1.windows.count) }, apps: apps)
    }
}
