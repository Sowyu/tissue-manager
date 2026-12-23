import AppKit

/// The arrangement survives restarts: window ids stay valid for as long as their apps keep running.
extension World {
    private static let file = URL.applicationSupportDirectory.appending(path: "Tissue Manager/arrangement.json")
    private static let disk = DispatchQueue(label: "arrangement", qos: .utility)

    static func save(_ world: World, atOnce: Bool = false) {
        guard !Trial.isOn else { return }
        // A burst of changes is written once, when it's over.
        pending?.cancel()
        let work = DispatchWorkItem {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(world).write(to: file, options: .atomic)
        }
        pending = work
        if atOnce { disk.sync(execute: work) } else { disk.asyncAfter(deadline: .now() + 1, execute: work) }
    }

    private static var pending: DispatchWorkItem?

    static func load() -> World? {
        guard !Trial.isOn, let data = try? Data(contentsOf: file), let world = try? JSONDecoder().decode(World.self, from: data),
              !world.workspaces.isEmpty else { return nil }
        return world
    }
}

/// `TISSUE_ONLY=<app name>` manages that one app and leaves every other window alone, for trying a build safely.
enum Trial {
    private static let app = ProcessInfo.processInfo.environment["TISSUE_ONLY"]
    static var isOn: Bool { app != nil }
    static func allows(_ running: NSRunningApplication) -> Bool { app == nil || running.localizedName == app }
}
