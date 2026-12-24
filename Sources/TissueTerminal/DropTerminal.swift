import AppKit

/// The drop-down terminal: slides in from the top edge of a screen and back out.
///
/// The panel and its shell are created up front, so the first toggle only has to slide.
@MainActor
public final class DropTerminal {
    /// Size as shares of the screen, how strongly the background tints the glass, and the room to leave at the top.
    public struct Look: Equatable {
        var width, height, tint, top: Double
        public init(width: Double, height: Double, tint: Double, top: Double) {
            (self.width, self.height, self.tint, self.top) = (width, height, tint, top)
        }
    }

    public private(set) var isVisible = false
    public var look = Look(width: 0.5, height: 0.35, tint: 0.82, top: 44) {
        didSet {
            guard look != oldValue else { return }
            panel.look = look
            if let screen = panel.screen ?? NSScreen.main { panel.fit(to: screen) }
        }
    }
    private let shell: ShellSession
    private let panel: DropPanel

    public init() {
        let config = GhosttyConfig.load()
        shell = ShellSession(config: config)
        panel = DropPanel(terminal: shell.view, config: config)
        shell.onExit = { [weak self] in self?.hide() }
        panel.onClose = { [weak self] in self?.hide() }
        if let screen = NSScreen.main { panel.fit(to: screen) }
        shell.startIfNeeded()
    }

    public func toggle(on screen: NSScreen) {
        if isVisible { hide() } else { show(on: screen) }
    }

    /// Keeps an open terminal in place when the display changes.
    public func refit(on screen: NSScreen) {
        if isVisible { panel.fit(to: screen) }
    }

    private func show(on screen: NSScreen) {
        isVisible = true
        panel.fit(to: screen)
        shell.startIfNeeded()
        panel.slideIn()
    }

    private func hide() {
        guard isVisible else { return }
        isVisible = false
        panel.slideOut()
    }
}
