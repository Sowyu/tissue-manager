import AppKit

/// Permissions belong to an app in one place. Opened from a disk image or from Downloads, macOS runs a hidden copy at a
/// path that is different each time, and nothing you allow sticks. So we offer to move first.
@MainActor
enum Placement {
    static func isTemporary(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") || path.hasPrefix(home + "/Downloads/") || path.hasPrefix(home + "/Desktop/")
    }

    /// False if the app should stop here, because it is moving or was told to quit.
    static func settle() -> Bool {
        let source = Bundle.main.bundleURL
        guard isTemporary(source.path) else { return true }
        let alert = NSAlert()
        alert.messageText = "Move Tissue Manager to Applications?"
        alert.informativeText = "It can't keep the permissions it needs from where it is now."
        alert.addButton(withTitle: "Move and Reopen")
        alert.addButton(withTitle: "Quit")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return false }
        quitOthers()
        do { relaunch(as: try move(source)) } catch {
            let failed = NSAlert()
            failed.messageText = "Couldn't move it"
            failed.informativeText = "Drag Tissue Manager to your Applications folder in Finder, then open it from there.\n\n\(error.localizedDescription)"
            failed.runModal()
            NSApp.terminate(nil)
        }
        return false
    }

    /// Two of us would fight over the same windows. The one just opened stays: it's what you asked for, and usually newer.
    static func quitOthers() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: id) where other.processIdentifier != getpid() {
            other.terminate()
            // It brings its windows back on screen first, which takes a moment.
            for _ in 0..<60 where kill(other.processIdentifier, 0) == 0 { usleep(50_000) }
            if kill(other.processIdentifier, 0) == 0 { other.forceTerminate() }
        }
    }

    private static func move(_ source: URL) throws -> URL {
        let files = FileManager.default
        let shared = URL(filePath: "/Applications"), own = files.homeDirectoryForCurrentUser.appending(path: "Applications")
        let folder = files.isWritableFile(atPath: shared.path) ? shared : own
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: "Tissue Manager.app")
        if files.fileExists(atPath: target.path) { try files.trashItem(at: target, resultingItemURL: nil) }
        try files.copyItem(at: source, to: target)
        // You already allowed this copy to open. Left on, the download mark would send the new one to a hidden path again.
        try runTool("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path])
        return target
    }
}
