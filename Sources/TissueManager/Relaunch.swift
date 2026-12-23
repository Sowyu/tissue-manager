import AppKit

/// Quits, and opens `app` once we're gone.
@MainActor
func relaunch(as app: URL = Bundle.main.bundleURL) {
    let opener = Process()
    opener.executableURL = URL(filePath: "/bin/sh")
    opener.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.1; done; open \"$0\"", app.path]
    try? opener.run()
    NSApp.terminate(nil)
}

/// Runs a system tool to the end. Not for the main thread.
@discardableResult
func runTool(_ path: String, _ arguments: [String]) throws -> Int32 {
    let tool = Process()
    tool.executableURL = URL(filePath: path)
    tool.arguments = arguments
    tool.standardOutput = FileHandle.nullDevice
    tool.standardError = FileHandle.nullDevice
    try tool.run()
    tool.waitUntilExit()
    return tool.terminationStatus
}
