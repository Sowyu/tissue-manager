import AppKit
import SwiftTerm

/// A login shell and the terminal view that shows it. The view outlives the shell, so a new shell can take over.
@MainActor
final class ShellSession {
    let view: LocalProcessTerminalView
    var onExit: () -> Void = {}
    private var isRunning = false
    private var hasRunBefore = false

    init(config: GhosttyConfig) {
        let options = TerminalOptions(cursorStyle: config.cursorBlinks ? .blinkBlock : .steadyBlock, scrollback: 5_000)
        view = LocalProcessTerminalView(frame: .zero, font: config.font, options: options)
        view.apply(config)
        view.processDelegate = self
    }

    func startIfNeeded() {
        guard !isRunning else { return }
        if hasRunBefore {
            view.resetToInitialState()
            // A reset leaves the cursor hidden if the last program did.
            view.feed(text: "\u{1b}[?25h")
            view.clearScrollback()
        }
        let shell = LoginShell.current
        view.startProcess(
            executable: shell.path, environment: shell.environment, execName: shell.loginName, currentDirectory: shell.home)
        isRunning = true
        hasRunBefore = true
    }
}

extension ShellSession: LocalProcessTerminalViewDelegate {
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        isRunning = false
        onExit()
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        isRunning = false
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

private extension TerminalView {
    func apply(_ config: GhosttyConfig) {
        nativeForegroundColor = config.foreground.nsColor
        // Clear, because the glass behind the text carries the tint. Programs that ask for the background still get its RGB.
        nativeBackgroundColor = config.background.nsColor.withAlphaComponent(0)
        installColors(config.palette.map(\.terminalColor))
        // Bold text keeps its colour, as in Ghostty, while colours 8 to 15 stay distinct from 0 to 7.
        useBrightColors = false
        collapseBrightColorsToBase = false
        caretColor = (config.cursor ?? config.foreground).nsColor
        caretTextColor = (config.cursorText ?? config.background).nsColor
        selectedTextBackgroundColor = (config.selectionBackground ?? config.foreground).nsColor
        selectedTextForegroundColor = (config.selectionForeground ?? config.background).nsColor
        bellStyle = .none // as in Ghostty
        // Left Option is Meta; right Option still types the layout's characters, such as – and €.
        optionAsMetaSide = .left
        optionAsMetaKeyForFunctionalKeys = true
    }
}
