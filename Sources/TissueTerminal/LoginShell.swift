import Foundation

/// The user's shell, set up the way a login from a terminal app would start it.
struct LoginShell {
    let path: String
    let home = NSHomeDirectory()
    let environment: [String]

    /// A leading dash in argv[0] is what tells a shell to run as a login shell.
    var loginName: String { "-" + (path as NSString).lastPathComponent }

    static var current: LoginShell { LoginShell(inherited: ProcessInfo.processInfo.environment) }

    init(inherited: [String: String]) {
        // The shell on record may since have been uninstalled.
        path = [inherited["SHELL"], Self.shellFromUserRecord].compactMap { $0 }.first(where: FileManager.default.isExecutableFile) ?? "/bin/zsh"
        // Only these pass through: variables of whatever launched the host (another terminal, Xcode) would mislead programs.
        let passedThrough = ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "SSH_AUTH_SOCK", "XPC_FLAGS", "__CF_USER_TEXT_ENCODING"]
        var variables = inherited.filter { passedThrough.contains($0.key) || $0.key.hasPrefix("LC_") }
        variables["SHELL"] = path
        variables["TERM"] = "xterm-256color"
        variables["COLORTERM"] = "truecolor"
        // Apps started by launchd get no locale at all.
        variables["LANG"] = inherited["LANG"].flatMap { $0.uppercased().hasSuffix("UTF-8") ? $0 : nil } ?? "en_US.UTF-8"
        environment = variables.map { "\($0.key)=\($0.value)" }
    }

    private static var shellFromUserRecord: String? {
        guard let shell = getpwuid(getuid())?.pointee.pw_shell else { return nil }
        return String(cString: shell)
    }
}
