import AppKit
import SwiftTerm

/// A borderless glass panel that hangs below the bar and slides out from behind it.
///
/// Being a non-activating panel is what makes focus work: it takes the keyboard while the previous app stays active,
/// so ordering it out hands the keyboard straight back, or to whichever app the user has switched to since.
final class DropPanel: NSPanel {
    private enum Metrics {
        static let cornerRadius: CGFloat = 18
        /// 0.4% white. The window server draws the glass, so the window itself counts as transparent there and clicks
        /// would fall through it without this.
        static let clickCatcher = NSColor.white.withAlphaComponent(0.004)
    }

    var look = DropTerminal.Look(width: 0.5, height: 0.35, tint: 0.82, top: 44) { didSet { applyTint() } }

    /// Cmd-Q or Cmd-W was pressed.
    var onClose: () -> Void = {}

    private let background: NSColor
    private let terminal: TerminalView
    private let padding: NSEdgeInsets
    private let glass = NSGlassEffectView()
    private let content = NSView()
    private let slider: VerticalSlider

    init(terminal: TerminalView, config: GhosttyConfig) {
        self.terminal = terminal
        padding = config.padding
        background = config.background.nsColor
        let tray = NSView()
        slider = VerticalSlider(view: tray)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Above every normal and floating window, and one below the bar, so the panel passes behind the pills.
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        appearance = NSAppearance(named: config.background.isDark ? .darkAqua : .aqua)

        glass.style = .clear
        glass.cornerRadius = Metrics.cornerRadius
        content.wantsLayer = true
        content.layer?.backgroundColor = Metrics.clickCatcher.cgColor
        content.layer?.cornerRadius = Metrics.cornerRadius
        content.addSubview(terminal)
        glass.contentView = content
        tray.wantsLayer = true
        tray.addSubview(glass)
        let root = NSView()
        root.wantsLayer = true
        root.addSubview(tray)
        contentView = root
        applyTint()
    }

    private func applyTint() { glass.tintColor = background.withAlphaComponent(look.tint) }

    override var canBecomeKey: Bool { true }

    /// Borderless windows otherwise get pushed below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Sizes the panel for `screen`. The window reaches up to the screen's edge, so the slide happens inside it and
    /// never spills onto a display arranged above.
    func fit(to screen: NSScreen) {
        let width = (screen.frame.width * look.width).rounded()
        let height = (screen.frame.height * look.height).rounded()
        let windowHeight = height + look.top
        let windowFrame = NSRect(
            x: (screen.frame.midX - width / 2).rounded(), y: screen.frame.maxY - windowHeight, width: width, height: windowHeight)
        guard frame != windowFrame else { return }
        setFrame(windowFrame, display: false)

        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        slider.view.frame = bounds
        slider.travel = windowHeight
        glass.frame = bounds
        content.frame = bounds
        terminal.frame = NSRect(
            x: padding.left, y: padding.bottom,
            width: width - padding.left - padding.right, height: height - padding.top - padding.bottom)
    }

    func slideIn() {
        slider.slideIn()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(terminal)
    }

    func slideOut() {
        slider.slideOut { [weak self] in self?.orderOut(nil) }
    }

    /// Accessory apps have no Edit menu to route these.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "c": copySelection()
        case "v": terminal.paste(self)
        case "k": clear()
        // Left to the main menu, Cmd-Q would quit the whole window manager.
        case "q", "w": onClose()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Copying with nothing selected would empty the clipboard.
    private func copySelection() {
        if terminal.selectionActive { terminal.copy(self) }
    }

    /// Drops the history, then asks the program to redraw with ^L so a half-typed command line survives.
    private func clear() {
        terminal.clearScrollback()
        terminal.send([0x0C])
    }
}
