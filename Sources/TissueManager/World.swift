import CoreGraphics

typealias WindowID = CGWindowID

/// Where everything is: five workspaces, each a horizontal strip of columns. Pure data, no AppKit,
/// so every rule here can be tested without a window on screen. Coordinates are top-left origin.
struct World: Codable, Equatable {
    struct Column: Codable, Equatable {
        var windows: [WindowID]
        /// Share of the usable width, gap included, so 0.5 + 0.5 fits exactly.
        var width: CGFloat = Config.newColumnWidth
        var focusedRow = 0

        var focused: WindowID { windows[min(focusedRow, windows.count - 1)] }
    }

    struct Workspace: Codable, Equatable {
        var columns: [Column] = []
        var floating: [WindowID] = []
        var focusedColumn = 0
        var floatingFocus: WindowID?
        /// How far the view has scrolled along the strip.
        var viewX: CGFloat = 0

        var isEmpty: Bool { columns.isEmpty && floating.isEmpty }
        var windows: [WindowID] { columns.flatMap(\.windows) + floating }
        var focused: WindowID? {
            floatingFocus ?? (columns.indices.contains(focusedColumn) ? columns[focusedColumn].focused : floating.last)
        }
    }

    var workspaces = Array(repeating: Workspace(), count: Config.workspaceCount)
    var active = 0
    /// Widths apps refused to go below, learned from what they did when asked.
    var minWidths: [WindowID: CGFloat] = [:]
    /// Widths apps refused to go above: System Settings has just the one. Optional so older saved layouts still load.
    var maxWidths: [WindowID: CGFloat]?
    /// The least they accept for heights, which only matter in a stack. Optional so older saved layouts still load.
    var minHeights: [WindowID: CGFloat]?
    /// How wide floating windows were as columns, for when they go back. Optional so older saved layouts still load.
    private var columnWidths: [WindowID: CGFloat]?
    /// Where hidden, minimised and fullscreen windows were, for when they come back.
    private var away: [WindowID: Spot]?

    private struct Spot: Codable, Equatable {
        let workspace, column: Int; let width: CGFloat?; let order: Int
        /// Its place in a stack, and who it shared that with.
        var row: Int?, mates: [WindowID]?
    }

    var focused: WindowID? { workspaces[active].focused }

    // MARK: Finding windows

    enum Place: Equatable { case tiled(ws: Int, column: Int, row: Int), floating(ws: Int) }

    func place(of id: WindowID) -> Place? {
        for (w, ws) in workspaces.enumerated() {
            for (c, column) in ws.columns.enumerated() {
                if let r = column.windows.firstIndex(of: id) { return .tiled(ws: w, column: c, row: r) }
            }
            if ws.floating.contains(id) { return .floating(ws: w) }
        }
        return nil
    }

    func workspace(of id: WindowID) -> Int? {
        switch place(of: id) {
        case let .tiled(ws, _, _), let .floating(ws): ws
        case nil: nil
        }
    }

    // MARK: Changing it

    /// Opens a new column to the right of the focused one.
    mutating func insert(_ id: WindowID, workspace w: Int, floats: Bool, focus: Bool, area: CGRect) {
        guard place(of: id) == nil else { return }
        // With no tiles, the last floating window has the focus. Say so before another takes that place.
        if !focus, workspaces[w].columns.isEmpty, workspaces[w].floatingFocus == nil { workspaces[w].floatingFocus = workspaces[w].floating.last }
        if floats {
            workspaces[w].floating.append(id)
        } else {
            let at = workspaces[w].columns.isEmpty ? 0 : workspaces[w].focusedColumn + 1
            workspaces[w].columns.insert(Column(windows: [id]), at: at)
        }
        if focus { self.focus(id, area: area) }
    }

    /// Takes a window out, closing its column if that empties it. Focus falls to the column on the left.
    @discardableResult
    mutating func remove(_ id: WindowID, area: CGRect) -> CGFloat? {
        guard let place = place(of: id) else { return nil }
        var width: CGFloat?
        switch place {
        case let .floating(w):
            workspaces[w].floating.removeAll { $0 == id }
            if workspaces[w].floatingFocus == id { workspaces[w].floatingFocus = workspaces[w].columns.isEmpty ? workspaces[w].floating.last : nil }
        case let .tiled(w, c, r):
            var ws = workspaces[w]
            width = ws.columns[c].width
            ws.columns[c].windows.remove(at: r)
            if ws.columns[c].windows.isEmpty {
                ws.columns.remove(at: c)
                if c <= ws.focusedColumn { ws.focusedColumn = max(0, ws.focusedColumn - 1) }
            } else if ws.columns[c].focusedRow >= r {
                ws.columns[c].focusedRow = max(0, ws.columns[c].focusedRow - 1)
            }
            workspaces[w] = ws
            reveal(w, area: area)
        }
        return width
    }

    /// Takes a window out for now, remembering its spot.
    mutating func setAside(_ id: WindowID, area: CGRect) {
        guard let place = place(of: id) else { return }
        var mates: [WindowID] = []
        if case let .tiled(w, c, _) = place { mates = workspaces[w].columns[c].windows.filter { $0 != id } }
        let width = remove(id, area: area), order = (away?.values.map(\.order).max() ?? 0) + 1
        let spot = switch place {
        case let .tiled(w, c, r): Spot(workspace: w, column: c, width: width, order: order, row: r, mates: mates)
        case let .floating(w): Spot(workspace: w, column: 0, width: nil, order: order)
        }
        away = (away ?? [:]).merging([id: spot]) { $1 }
    }

    /// Spots only line up if windows come back in the opposite order to the one they left in.
    func returnOrder(_ id: WindowID) -> Int { -(away?[id]?.order ?? 0) }

    /// Puts a window back where it was. False if it was never set aside.
    mutating func bringBack(_ id: WindowID, focus: Bool, area: CGRect) -> Bool {
        guard place(of: id) == nil, let spot = away?.removeValue(forKey: id) else { return false }
        let w = min(spot.workspace, workspaces.count - 1)
        if let mate = spot.mates?.first(where: { place(of: $0) != nil }), case let .tiled(w, c, _) = place(of: mate) {
            let r = min(spot.row ?? 0, workspaces[w].columns[c].windows.count)
            workspaces[w].columns[c].windows.insert(id, at: r)
            if r <= workspaces[w].columns[c].focusedRow { workspaces[w].columns[c].focusedRow += 1 }
            reveal(w, area: area)
        } else if let width = spot.width {
            let c = min(spot.column, workspaces[w].columns.count)
            workspaces[w].columns.insert(Column(windows: [id], width: width), at: c)
            if workspaces[w].columns.count > 1, c <= workspaces[w].focusedColumn { workspaces[w].focusedColumn += 1 }
            reveal(w, area: area)
        } else {
            workspaces[w].floating.append(id)
        }
        if focus { self.focus(id, area: area) }
        return true
    }

    mutating func forget(_ id: WindowID, area: CGRect) {
        remove(id, area: area)
        minWidths[id] = nil
        maxWidths?[id] = nil
        minHeights?[id] = nil
        columnWidths?[id] = nil
        away?[id] = nil
    }

    /// An app swapped one window for another in the same spot (a native tab switch).
    mutating func replace(_ old: WindowID, with new: WindowID) {
        for w in workspaces.indices {
            for c in workspaces[w].columns.indices {
                workspaces[w].columns[c].windows = workspaces[w].columns[c].windows.map { $0 == old ? new : $0 }
            }
            workspaces[w].floating = workspaces[w].floating.map { $0 == old ? new : $0 }
            if workspaces[w].floatingFocus == old { workspaces[w].floatingFocus = new }
        }
        minWidths[new] = minWidths.removeValue(forKey: old)
        let most = maxWidths?.removeValue(forKey: old)
        maxWidths?[new] = most
        let height = minHeights?.removeValue(forKey: old)
        minHeights?[new] = height
    }

    mutating func focus(_ id: WindowID, area: CGRect) {
        switch place(of: id) {
        case let .tiled(w, c, r):
            active = w
            workspaces[w].focusedColumn = c
            workspaces[w].columns[c].focusedRow = r
            workspaces[w].floatingFocus = nil
            reveal(w, area: area)
        case let .floating(w):
            active = w
            workspaces[w].floatingFocus = id
        case nil: break
        }
    }

    mutating func focusColumn(by step: Int, area: CGRect) {
        let ws = workspaces[active]
        guard !ws.columns.isEmpty else { return }
        workspaces[active].floatingFocus = nil
        workspaces[active].focusedColumn = min(max(ws.focusedColumn + step, 0), ws.columns.count - 1)
        reveal(active, area: area)
    }

    /// Moves inside a stacked column first, and on to the next workspace from its last window.
    mutating func focusRowOrWorkspace(by step: Int) {
        let ws = workspaces[active]
        if ws.floatingFocus == nil, ws.columns.indices.contains(ws.focusedColumn) {
            let row = ws.columns[ws.focusedColumn].focusedRow + step
            if ws.columns[ws.focusedColumn].windows.indices.contains(row) {
                workspaces[active].columns[ws.focusedColumn].focusedRow = row
                return
            }
        }
        switchWorkspace(by: step)
    }

    mutating func switchWorkspace(by step: Int) {
        active = workspace(active, movedBy: step)
    }

    /// Past the last workspace comes the first one again, unless that is turned off.
    func workspace(_ w: Int, movedBy step: Int) -> Int {
        let n = workspaces.count
        return Config.wrapsWorkspaces ? (((w + step) % n) + n) % n : min(max(w + step, 0), n - 1)
    }

    /// Adds empty workspaces, or takes some away and moves their windows onto the last one left.
    mutating func setCount(_ n: Int, area: CGRect) {
        while workspaces.count < n { workspaces.append(Workspace()) }
        guard workspaces.count > n else { return }
        let removed = workspaces[n...], focused = focused
        workspaces.removeSubrange(n...)
        for ws in removed {
            workspaces[n - 1].columns += ws.columns
            workspaces[n - 1].floating += ws.floating
        }
        active = min(active, n - 1)
        reveal(n - 1, area: area)
        if let focused { focus(focused, area: area) }
    }

    mutating func send(_ id: WindowID, to w: Int, area: CGRect) {
        guard let from = place(of: id), workspace(of: id) != w else { return }
        let width = remove(id, area: area)
        if case .floating = from {
            workspaces[w].floating.append(id)
        } else {
            let at = workspaces[w].columns.isEmpty ? 0 : workspaces[w].focusedColumn + 1
            workspaces[w].columns.insert(Column(windows: [id], width: width ?? Config.newColumnWidth), at: at)
            workspaces[w].focusedColumn = at
            reveal(w, area: area)
        }
    }

    enum Drop: Equatable {
        /// A column of its own, before the column now at this index.
        case column(ws: Int, index: Int)
        /// Into an existing column, before this row.
        case stack(ws: Int, column: Int, row: Int)
    }

    /// Drops a dragged window. Indices refer to the layout as it was before the window was lifted out.
    mutating func move(_ id: WindowID, to drop: Drop, area: CGRect) {
        guard case let .tiled(w0, c0, r0) = place(of: id) else {
            // Floating windows have no place in the strip, only a workspace.
            switch drop { case let .column(w, _), let .stack(w, _, _): send(id, to: w, area: area) }
            return
        }
        let alone = workspaces[w0].columns[c0].windows.count == 1
        switch drop {
        case .column(let w, var index):
            if w == w0, alone, index == c0 || index == c0 + 1 { return }
            let width = remove(id, area: area) ?? Config.newColumnWidth
            if w == w0, alone, index > c0 { index -= 1 }
            workspaces[w].columns.insert(Column(windows: [id], width: width), at: min(index, workspaces[w].columns.count))
        case .stack(let w, var c, var row):
            guard workspaces[w].columns.indices.contains(c) else { return }
            if w == w0, c == c0, row == r0 || row == r0 + 1 { return }
            if w == w0, c == c0, row > r0 { row -= 1 }
            remove(id, area: area)
            if w == w0, alone, c > c0 { c -= 1 }
            workspaces[w].columns[c].windows.insert(id, at: min(row, workspaces[w].columns[c].windows.count))
        }
        let shown = active
        focus(id, area: area)
        active = shown
        refit(area: area)
    }

    mutating func toggleFloating(_ id: WindowID, area: CGRect) {
        guard let place = place(of: id) else { return }
        let width = remove(id, area: area)
        switch place {
        case let .tiled(w, _, _):
            columnWidths = (columnWidths ?? [:]).merging([id: width ?? Config.newColumnWidth]) { $1 }
            insert(id, workspace: w, floats: true, focus: true, area: area)
        case let .floating(w):
            insert(id, workspace: w, floats: false, focus: false, area: area)
            if let width = columnWidths?.removeValue(forKey: id), case let .tiled(_, c, _) = self.place(of: id) { workspaces[w].columns[c].width = width }
            focus(id, area: area)
        }
    }

    /// Steps to the next preset that looks any different: apps with a minimum width come out the same at several.
    mutating func cycleWidth(area: CGRect) {
        let ws = workspaces[active], c = ws.focusedColumn, presets = Config.widthPresets
        guard ws.floatingFocus == nil, ws.columns.indices.contains(c) else { return }
        let now = ws.columns[c].width, shown = columnWidth(active, c, area: area)
        let order = presets.filter { $0 > now + 0.01 } + presets.filter { $0 <= now + 0.01 }
        for width in order {
            workspaces[active].columns[c].width = width
            if abs(columnWidth(active, c, area: area) - shown) > 1 { break }
        }
        reveal(active, area: area)
    }

    mutating func setAllWidths(_ width: CGFloat, area: CGRect) {
        for w in workspaces.indices {
            for c in workspaces[w].columns.indices { workspaces[w].columns[c].width = width }
            reveal(w, area: area)
        }
    }

    mutating func centerColumn(area: CGRect) {
        let ws = workspaces[active]
        guard ws.columns.indices.contains(ws.focusedColumn) else { return }
        let x = columnX(active, area: area)[ws.focusedColumn]
        workspaces[active].viewX = x - (area.width - columnWidth(active, ws.focusedColumn, area: area)) / 2
    }

    // MARK: Geometry

    func columnWidth(_ w: Int, _ c: Int, area: CGRect) -> CGFloat {
        let column = workspaces[w].columns[c]
        let wanted = ((area.width + Config.gap) * column.width - Config.gap).rounded()
        // No wider than its windows can fill, or the wallpaper shows through beside them.
        let most = column.windows.map { maxWidths?[$0] ?? .infinity }.max() ?? .infinity
        return max(min(wanted, most), column.windows.compactMap { minWidths[$0] }.max() ?? 0)
    }

    /// Each column's left edge along the strip, plus one last entry for the end of the strip.
    func columnX(_ w: Int, area: CGRect) -> [CGFloat] {
        var x: CGFloat = 0
        var out: [CGFloat] = [0]
        for c in workspaces[w].columns.indices {
            x += columnWidth(w, c, area: area) + Config.gap
            out.append(x)
        }
        return out
    }

    func maxViewX(_ w: Int, area: CGRect) -> CGFloat {
        max(0, columnX(w, area: area).last! - Config.gap - area.width)
    }

    /// Scrolls only as far as needed to bring the focused column fully into view.
    mutating func reveal(_ w: Int, area: CGRect) {
        let ws = workspaces[w]
        guard ws.columns.indices.contains(ws.focusedColumn) else { workspaces[w].viewX = 0; return }
        let left = columnX(w, area: area)[ws.focusedColumn]
        let right = left + columnWidth(w, ws.focusedColumn, area: area)
        var v = min(max(ws.viewX, 0), maxViewX(w, area: area))
        if right > v + area.width { v = right - area.width }
        if left < v { v = left }
        workspaces[w].viewX = v
    }

    /// Where swipes rest: each column in turn at the left edge, and the end of the strip.
    func swipeStops(_ w: Int, area: CGRect) -> [CGFloat] {
        let xs = columnX(w, area: area), limit = maxViewX(w, area: area)
        var stops: Set<CGFloat> = [0, limit]
        for c in workspaces[w].columns.indices {
            // A stop just short of the end would make for a swipe that hardly moves.
            if xs[c] < limit - area.width * 0.1 { stops.insert(xs[c]) }
            // A column wider than the screen takes two swipes to see all of.
            let far = xs[c] + columnWidth(w, c, area: area) - area.width
            if far > xs[c] + 1, far < limit { stops.insert(far) }
        }
        return stops.sorted()
    }

    /// How far one swipe can go from where the view rests, or is about to: one stop either way.
    func swipeReach(area: CGRect) -> ClosedRange<CGFloat> {
        let stops = swipeStops(active, area: area), start = workspaces[active].viewX
        return (stops.last { $0 < start - 1 } ?? min(start, stops[0]))...(stops.first { $0 > start + 1 } ?? max(start, stops[stops.count - 1]))
    }

    /// Ends a sideways swipe: one stop along, and focus on a column that is actually in view. It counts from where the
    /// view is heading rather than from where it is, so quick swipes add up. With no further to go, focus moves instead.
    mutating func swipe(by step: Int, area: CGRect) {
        let ws = workspaces[active]
        guard step != 0, !ws.columns.isEmpty else { return }
        let reach = swipeReach(area: area), rest = step > 0 ? reach.upperBound : reach.lowerBound
        guard abs(rest - ws.viewX) > 1 else { return focusColumn(by: step, area: area) }
        workspaces[active].viewX = rest
        let xs = columnX(active, area: area)
        let visible = ws.columns.indices.filter { xs[$0] >= rest - 1 && xs[$0] + columnWidth(active, $0, area: area) <= rest + area.width + 1 }
        // A column wider than the screen never fits; whichever fills most of the view counts then.
        func shown(_ c: Int) -> CGFloat { min(xs[c] + columnWidth(active, c, area: area), rest + area.width) - max(xs[c], rest) }
        let fullest = ws.columns.indices.max { shown($0) < shown($1) }
        if let nearest = visible.min(by: { abs($0 - ws.focusedColumn) < abs($1 - ws.focusedColumn) }) ?? fullest {
            if nearest != ws.focusedColumn { workspaces[active].floatingFocus = nil }
            workspaces[active].focusedColumn = nearest
        }
    }

    /// How tall each window of a column is: equal shares, except that nothing gets less than its minimum.
    func rowHeights(_ column: Column, area: CGRect) -> [CGFloat] {
        let least = column.windows.map { minHeights?[$0] ?? 0 }
        var room = area.height - Config.gap * CGFloat(least.count - 1), sharing = Set(least.indices)
        // Whoever needs more than an equal share gets it, which leaves less for the others to share.
        while let greedy = sharing.first(where: { least[$0] > room / CGFloat(sharing.count) }) {
            sharing.remove(greedy)
            room -= least[greedy]
        }
        return least.indices.map { sharing.contains($0) ? room / CGFloat(sharing.count) : least[$0] }
    }

    /// Makes the layout fit again after the space, or what windows need of it, changed.
    mutating func refit(area: CGRect) {
        splitCrowdedStacks(area: area)
        for w in workspaces.indices { reveal(w, area: area) }
    }

    /// Gives windows their own column when their stack is too short for everyone's minimum height.
    mutating func splitCrowdedStacks(area: CGRect) {
        for w in workspaces.indices {
            var c = 0
            while c < workspaces[w].columns.count {
                let column = workspaces[w].columns[c]
                let needed = column.windows.map { minHeights?[$0] ?? 0 }.reduce(0, +) + Config.gap * CGFloat(column.windows.count - 1)
                guard column.windows.count > 1, needed > area.height else { c += 1; continue }
                let focused = column.focused, moved = workspaces[w].columns[c].windows.removeLast()
                workspaces[w].columns[c].focusedRow = min(column.focusedRow, column.windows.count - 2)
                workspaces[w].columns.insert(Column(windows: [moved], width: column.width), at: c + 1)
                if workspaces[w].focusedColumn > c || (workspaces[w].focusedColumn == c && focused == moved) { workspaces[w].focusedColumn += 1 }
            }
        }
    }

    /// Tiled frames of one workspace in strip coordinates: x from the strip's start, y from the top of the area.
    func stripFrames(_ w: Int, area: CGRect) -> [WindowID: CGRect] {
        let xs = columnX(w, area: area)
        var out: [WindowID: CGRect] = [:]
        for (c, column) in workspaces[w].columns.enumerated() {
            let width = columnWidth(w, c, area: area)
            var y: CGFloat = 0
            for (id, height) in zip(column.windows, rowHeights(column, area: area)) {
                out[id] = CGRect(x: xs[c], y: y.rounded(), width: width, height: (y + height).rounded() - y.rounded())
                y += height + Config.gap
            }
        }
        return out
    }
}
