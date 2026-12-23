import CoreGraphics
import Foundation
import Testing
@testable import TissueManager

private let screen = CGSize(width: 1800, height: 1169)
private let area = CGRect(x: 12, y: 47, width: 1776, height: 1110)

private func world(_ counts: [Int]) -> World {
    var w = World(), id: WindowID = 1
    for (ws, n) in counts.enumerated() {
        for _ in 0..<n {
            w.insert(id, workspace: ws, floats: false, focus: false, area: area)
            w.workspaces[ws].columns[w.workspaces[ws].columns.count - 1].width = 1
            w.workspaces[ws].focusedColumn = w.workspaces[ws].columns.count - 1
            id += 1
        }
    }
    return w
}

@Test(arguments: [[0, 0, 0, 0, 0], [1, 0, 0, 0, 0], [3, 1, 0, 2, 0], [12, 5, 4, 3, 9]])
func traysFitAndStripsScroll(counts: [Int]) {
    let w = world(counts), o = Overview(w, area: area)
    for (i, slot) in o.slots.enumerated() {
        #expect(slot.tray.minY >= 47 && slot.tray.maxY <= screen.height)
        let shown = w.workspaces[i].windows.map { o.frames[$0]! }
        // Scrolled all the way, the last window is fully in view.
        if let last = shown.last { #expect(slot.origin.x + last.maxX * slot.scale - o.maxPan(i) <= slot.tray.maxX) }
        for (a, b) in zip(shown, shown.dropFirst()) { #expect(abs((b.minX - a.maxX) * slot.scale - Overview.gap) < 0.01) }
        if i > 0 { #expect(slot.tray.minY > o.slots[i - 1].tray.maxY) }
    }
}

@Test func dropLandsWhereItPoints() {
    let w = world([2, 0, 0, 0, 0]), o = Overview(w, area: area), slot = o.slots[0]
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: slot.origin.x + x * slot.scale, y: slot.origin.y + y * slot.scale) }
    #expect(o.drop(at: point(50, 500), world: w, area: area, pans: Array(repeating: 0, count: 5))?.drop == .column(ws: 0, index: 0))
    #expect(o.drop(at: point(1700, 500), world: w, area: area, pans: Array(repeating: 0, count: 5))?.drop == .column(ws: 0, index: 1))
    #expect(o.drop(at: point(900, 100), world: w, area: area, pans: Array(repeating: 0, count: 5))?.drop == .stack(ws: 0, column: 0, row: 0))
    #expect(o.drop(at: point(900, 1000), world: w, area: area, pans: Array(repeating: 0, count: 5))?.drop == .stack(ws: 0, column: 0, row: 1))
    let empty = o.slots[3].tray
    #expect(o.drop(at: CGPoint(x: empty.midX, y: empty.midY), world: w, area: area, pans: Array(repeating: 0, count: 5))?.drop == .column(ws: 3, index: 0))
}

@Test func scrollingRevealsNoFurtherThanNeeded() {
    let w = world([6, 0, 0, 0, 0]), o = Overview(w, area: area)
    #expect(o.maxPan(0) > 0 && o.maxPan(1) == 0)
    #expect(o.pan(showing: 1, in: 0, from: 0) == 0)
    #expect(o.pan(showing: 6, in: 0, from: 0) == o.maxPan(0))
    let there = o.pan(showing: 3, in: 0, from: 0)
    #expect(there > 0 && o.pan(showing: 3, in: 0, from: there) == there)
}

@Test func stackedWindowsKeepTheirGapAndShape() {
    var w = world([2, 0, 0, 0, 0])
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    let o = Overview(w, area: area), a = o.frames[1]!, b = o.frames[2]!, rest = w.stripFrames(0, area: area)[1]!
    #expect(abs((b.minY - a.maxY) * o.slots[0].scale - Overview.gap) < 0.01)
    #expect(abs(a.width / a.height - rest.width / rest.height) < 0.01 && b.maxY <= area.height + 0.01)
}
