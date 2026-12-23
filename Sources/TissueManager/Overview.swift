import AppKit

/// Where everything sits in the overview: a stack of glass trays, empty ones slim. Every tray fits on screen, and a
/// strip longer than its tray scrolls. Pure geometry, top-left origin.
struct Overview: Equatable {
    struct Slot: Equatable {
        var tray: CGRect
        /// Maps the workspace's strip into the tray.
        var origin: CGPoint
        var scale: CGFloat
    }

    let slots: [Slot]
    /// Tiled windows in their strip, spread out so the gaps still look like gaps once everything is small.
    let frames: [WindowID: CGRect]
    /// Each column's left edge in its strip, plus one last entry for where another column would go.
    private let columns: [[CGFloat]]

    static let rail: CGFloat = 52
    /// Between windows, in points on screen at any scale. The borders take about three from each side.
    static var gap: CGFloat { Config.now.overviewGap }
    private static let margin: CGFloat = 16
    private static let slim: CGFloat = 44
    private static let padding: CGFloat = 14
    private static let maxScale: CGFloat = 0.5

    init(_ world: World, area: CGRect) {
        // `area` already leaves out the menu bar and the Dock, and the gap around the windows.
        let screen = area.insetBy(dx: -Config.gap, dy: -Config.gap), top = area.minY + 5
        let left = screen.minX + Overview.rail, width = screen.maxX - left - Overview.margin
        let count = CGFloat(world.workspaces.count)
        let full = CGFloat(world.workspaces.filter { !$0.isEmpty }.count)
        let room = screen.maxY - top - Overview.margin - (count - 1) * Overview.trayGap - (count - full) * Overview.slim
        let tall = min(room / max(full, 1), area.height * Overview.maxScale + 2 * Overview.padding)
        let used = full * tall + (count - full) * Overview.slim + (count - 1) * Overview.trayGap
        var y = top + max(0, (screen.maxY - top - Overview.margin - used) / 2)

        var slots: [Slot] = [], columns: [[CGFloat]] = [], frames: [WindowID: CGRect] = [:]
        for w in world.workspaces.indices {
            let height = world.workspaces[w].isEmpty ? Overview.slim : tall
            let tray = CGRect(x: left, y: y, width: width, height: height)
            y += height + Overview.trayGap

            let widths = world.workspaces[w].columns.indices.map { world.columnWidth(w, $0, area: area) }
            let scale = (tall - 2 * Overview.padding) / area.height
            slots.append(Slot(tray: tray, origin: CGPoint(x: tray.minX + Overview.padding, y: tray.midY - area.height * scale / 2), scale: scale))

            let gap = Overview.gap / scale
            columns.append(widths.reduce(into: [0]) { $0.append($0.last! + $1 + gap) })
            for (c, column) in world.workspaces[w].columns.enumerated() {
                let n = CGFloat(column.windows.count), share = (area.height + gap) / n
                // Stacked windows give up a little size for their gap, in both directions so they keep their shape.
                let shrink = (share - gap) / ((area.height - Config.gap * (n - 1)) / n)
                for (r, id) in column.windows.enumerated() {
                    let size = CGSize(width: widths[c] * shrink, height: share - gap)
                    frames[id] = CGRect(x: columns[w][c] + (widths[c] - size.width) / 2, y: CGFloat(r) * share, width: size.width, height: size.height)
                }
            }
        }
        (self.slots, self.columns, self.frames) = (slots, columns, frames)
    }

    private static let trayGap: CGFloat = 12

    /// How far a strip can scroll, in points on screen. 0 when all of it fits.
    func maxPan(_ w: Int) -> CGFloat {
        let slot = slots[w]
        return max(0, columns[w].last! * slot.scale - Overview.gap - (slot.tray.width - 2 * Overview.padding))
    }

    /// The scroll that brings a window into view, moving no further than it has to, or puts it in the middle.
    func pan(showing id: WindowID?, in w: Int, from now: CGFloat, centred: Bool = false) -> CGFloat {
        let limit = maxPan(w), slot = slots[w], room = slot.tray.width - 2 * Overview.padding
        guard let id, let frame = frames[id] else { return min(max(now, 0), limit) }
        let left = frame.minX * slot.scale, right = frame.maxX * slot.scale
        let wanted = centred ? (left + right - room) / 2 : min(max(now, right - room), left)
        return min(max(wanted, 0), limit)
    }

    func workspace(at p: CGPoint) -> Int? {
        slots.indices.min { abs(slots[$0].tray.midY - p.y) - slots[$0].tray.height / 2 < abs(slots[$1].tray.midY - p.y) - slots[$1].tray.height / 2 }
    }

    /// Where a window let go at `p` would land: between two columns near their edges, or stacked into a column
    /// when over its middle. Also returns the line that marks the spot, in screen coordinates.
    /// `pans` is how far each strip is scrolled.
    func drop(at p: CGPoint, world: World, area: CGRect, pans: [CGFloat]) -> (drop: World.Drop, marker: CGRect)? {
        guard let w = workspace(at: p) else { return nil }
        var slot = slots[w]
        slot.origin.x -= pans[w]
        let xs = columns[w], gap = Overview.gap / slot.scale
        let x = (p.x - slot.origin.x) / slot.scale, y = (p.y - slot.origin.y) / slot.scale
        let thickness: CGFloat = 4
        func screen(_ r: CGRect) -> CGRect {
            CGRect(x: slot.origin.x + r.minX * slot.scale, y: slot.origin.y + r.minY * slot.scale, width: r.width * slot.scale, height: r.height * slot.scale)
        }
        func column(_ i: Int) -> (World.Drop, CGRect) {
            let line = screen(CGRect(x: xs[i] - gap / 2, y: 0, width: 0, height: area.height))
            let shown = line.height > slot.tray.height ? slot.tray.insetBy(dx: 0, dy: 8) : line
            return (.column(ws: w, index: i), CGRect(x: line.minX - thickness / 2, y: shown.minY, width: thickness, height: shown.height))
        }
        guard let c = world.workspaces[w].columns.indices.first(where: { x < xs[$0 + 1] - gap / 2 }) else {
            return column(world.workspaces[w].columns.count)
        }
        let width = xs[c + 1] - gap - xs[c], along = (x - xs[c]) / width
        if along < 0.25 { return column(c) }
        if along > 0.75 { return column(c + 1) }
        let n = world.workspaces[w].columns[c].windows.count
        let row = min(max(Int((y / area.height * CGFloat(n)).rounded()), 0), n)
        let lineY = min(max(CGFloat(row) * (area.height + gap) / CGFloat(n) - gap / 2, 0), area.height)
        let line = screen(CGRect(x: xs[c], y: lineY, width: width, height: 0))
        return (.stack(ws: w, column: c, row: row), CGRect(x: line.minX, y: line.minY - thickness / 2, width: line.width, height: thickness))
    }
}
