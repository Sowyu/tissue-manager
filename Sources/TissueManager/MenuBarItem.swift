import AppKit

/// The menu bar icon and its menu.
@MainActor
final class MenuBarItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var actions: [() -> Void] = []

    var isVisible: Bool {
        get { item.isVisible }
        set { item.isVisible = newValue }
    }

    init(overview: @escaping () -> Void, terminal: @escaping () -> Void, settings: @escaping () -> Void, tour: @escaping () -> Void) {
        super.init()
        item.button?.image = MenuBarItem.icon
        item.button?.setAccessibilityLabel("Tissue Manager")
        let menu = NSMenu()
        add("Overview", "rectangle.grid.1x2", to: menu, overview)
        add("Terminal", "terminal", to: menu, terminal)
        menu.addItem(.separator())
        add("Settings…", "gearshape", key: ",", to: menu, settings)
        add("Show Tour", "hand.wave", to: menu, tour)
        menu.addItem(.separator())
        add("Quit Tissue Manager", "power", key: "q", to: menu) { NSApp.terminate(nil) }
        item.menu = menu
    }

    private func add(_ title: String, _ symbol: String, key: String = "", to menu: NSMenu, _ action: @escaping () -> Void) {
        let entry = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
        entry.target = self
        entry.tag = actions.count
        entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        actions.append(action)
        menu.addItem(entry)
    }

    @objc private func run(_ sender: NSMenuItem) { actions[sender.tag]() }

    /// The app icon's three sheets, in one colour so macOS can tint it.
    private static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            func sheet(_ rect: NSRect, _ radius: CGFloat, _ alpha: CGFloat) {
                NSColor.black.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            sheet(NSRect(x: 1, y: 5, width: 4, height: 8), 1.4, 0.55)
            sheet(NSRect(x: 13, y: 5, width: 4, height: 8), 1.4, 0.55)
            sheet(NSRect(x: 6, y: 3, width: 6, height: 12), 1.8, 1)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
