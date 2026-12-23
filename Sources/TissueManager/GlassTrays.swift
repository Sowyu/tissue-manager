import AppKit

/// The overview's Liquid Glass: a tray behind each workspace and a numbered pill beside it, cut from the same
/// 22pt capsules as the bar. Trays sit behind the window pictures, pills in front.
final class GlassTrays: NSView {
    /// The numbered pills. A separate view so they can sit above the pictures.
    let rail = NSView()
    var onPick: (Int) -> Void = { _ in }

    static let corner: CGFloat = 18
    private static let pill = CGSize(width: 28, height: 22)
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private var trays: [NSGlassEffectView] = []
    private var pills: [NSGlassEffectView] = []
    private var numbers: [NSTextField] = []
    private var slots: [Overview.Slot] = []
    private var active = -1

    init(size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        rail.frame = bounds
        for w in 0..<Config.workspaceCount {
            let tray = NSGlassEffectView()
            tray.style = .clear
            tray.cornerRadius = Self.corner
            addSubview(tray)
            trays.append(tray)

            let number = NSTextField(labelWithString: "\(w + 1)")
            number.font = Self.font
            number.textColor = .white
            number.alignment = .center
            number.sizeToFit()
            number.frame.origin = CGPoint(x: (Self.pill.width - number.frame.width) / 2, y: (Self.pill.height - number.frame.height) / 2)
            let holder = PillButton(frame: CGRect(origin: .zero, size: Self.pill))
            holder.onClick = { [weak self] in self?.onPick(w) }
            holder.addSubview(number)
            let pill = NSGlassEffectView()
            pill.style = .clear
            pill.cornerRadius = Self.pill.height / 2
            pill.contentView = holder
            rail.addSubview(pill)
            pills.append(pill)
            numbers.append(number)
        }
        isHidden = true
        rail.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Glass ignores opacity, so it arrives by sliding in from the left. Moving the two holders is cheap; the
    /// glass inside only re-renders when a tray itself changes size.
    func place(_ next: [Overview.Slot], zoom: Double, active nextActive: Int) {
        isHidden = zoom <= 0
        rail.isHidden = isHidden
        guard !isHidden else { return }
        setFrameOrigin(CGPoint(x: -(1 - zoom) * bounds.width, y: 0))
        rail.setFrameOrigin(CGPoint(x: -(1 - zoom) * Overview.rail, y: 0))
        if next != slots {
            slots = next
            for (w, slot) in next.enumerated() {
                let t = slot.tray
                trays[w].frame = CGRect(x: t.minX, y: bounds.height - t.maxY, width: t.width, height: t.height)
                pills[w].frame = CGRect(origin: CGPoint(x: t.minX - (Overview.rail + Self.pill.width) / 2, y: bounds.height - t.midY - Self.pill.height / 2), size: Self.pill)
            }
        }
        if nextActive != active {
            active = nextActive
            for w in pills.indices {
                pills[w].tintColor = w == active ? NSColor.white.withAlphaComponent(0.18) : nil
                numbers[w].alphaValue = w == active ? 1 : 0.6
            }
        }
    }
}

private final class PillButton: NSView {
    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { onClick() }
}
