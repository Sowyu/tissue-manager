import CoreGraphics
import Testing
@testable import TissueManager

private let area = CGRect(x: 12, y: 47, width: 1776, height: 1110)

private func world(_ ids: [WindowID], width: CGFloat = 1) -> World {
    var w = World()
    for id in ids { w.insert(id, workspace: 0, floats: false, focus: true, area: area) }
    for c in w.workspaces[0].columns.indices { w.workspaces[0].columns[c].width = width }
    w.reveal(0, area: area)
    return w
}

private func order(_ w: World, _ ws: Int = 0) -> [[WindowID]] { w.workspaces[ws].columns.map(\.windows) }

@Test func newColumnsOpenToTheRightAndScrollIntoView() {
    let w = world([1, 2, 3])
    #expect(order(w) == [[1], [2], [3]])
    #expect(w.focused == 3)
    #expect(w.workspaces[0].viewX == 3576)
}

@Test func widthsMatchTheGrid() {
    let w = world([1, 2], width: 0.5)
    #expect(w.columnWidth(0, 0, area: area) == 882)
    #expect(w.maxViewX(0, area: area) == 0)
}

@Test func cycleWidthWrapsAround() {
    var w = world([1])
    var seen: [CGFloat] = []
    for _ in 0..<4 { w.cycleWidth(area: area); seen.append(w.workspaces[0].columns[0].width) }
    #expect(seen == [0.25, 0.5, 0.75, 1])
}

@Test func cyclingSkipsWidthsThatLookTheSame() {
    var w = world([1])
    w.minWidths[1] = 940
    var seen: [CGFloat] = []
    for _ in 0..<4 { w.cycleWidth(area: area); seen.append(w.columnWidth(0, 0, area: area)) }
    #expect(seen == [940, 1329, 1776, 940])
}

@Test func stacksShareHeightAroundMinimums() {
    var w = world([1, 2, 3])
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    w.minHeights = [1: 700]
    let f = w.stripFrames(0, area: area)
    #expect(f[1]!.height == 700 && f[1]!.maxY + 12 == f[2]!.minY && f[2]!.maxY == area.height)
}

@Test func aStackTooShortForItsWindowsSplits() {
    var w = world([1, 2, 3])
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    w.focus(2, area: area)
    w.minHeights = [1: 700, 2: 600]
    w.splitCrowdedStacks(area: area)
    #expect(order(w) == [[1], [2], [3]] && w.focused == 2)
}

@Test func stubbornAppsKeepTheirMinimumWidth() {
    var w = world([1, 2], width: 0.25)
    w.minWidths[1] = 800
    #expect(w.columnWidth(0, 0, area: area) == 800)
    #expect(w.columnX(0, area: area)[1] == 812)
}

@Test func columnsAreNoWiderThanTheirWindowsCanBe() {
    var w = world([1, 2], width: 0.5)
    w.maxWidths = [1: 757]
    #expect(w.columnWidth(0, 0, area: area) == 757)
    #expect(w.columnX(0, area: area)[1] == 769)
    // Stacked with a window that can fill the column, the column keeps its width.
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    #expect(w.columnWidth(0, 0, area: area) == 882)
}

@Test func swipeMovesOneColumnAtMost() {
    var w = world([1, 2, 3, 4])
    w.focusColumn(by: -3, area: area)
    w.swipe(by: 1, area: area)
    #expect(w.workspaces[0].viewX == 1788)
    #expect(w.focused == 2)
}

@Test func shortSwipeFallsBack() {
    var w = world([1, 2])
    w.swipe(by: 0, area: area)
    #expect(w.workspaces[0].viewX == 1788)
    #expect(w.focused == 2)
}

@Test func swipeKeepsFocusWhileItsColumnIsVisible() {
    var w = world([1, 2, 3], width: 0.5)
    w.focusColumn(by: -1, area: area)
    #expect(w.focused == 2)
    w.swipe(by: -1, area: area)
    #expect(w.focused == 2)
    #expect(w.workspaces[0].viewX == 0)
}

@Test func workspacesCycle() {
    var w = world([1])
    w.switchWorkspace(by: -1)
    #expect(w.active == 4)
    w.switchWorkspace(by: 1)
    #expect(w.active == 0)
}

@Test func dropsReorderStackAndCross() {
    var w = world([1, 2, 3])
    w.move(1, to: .column(ws: 0, index: 3), area: area)
    #expect(order(w) == [[2], [3], [1]])
    w.move(1, to: .stack(ws: 0, column: 0, row: 1), area: area)
    #expect(order(w) == [[2, 1], [3]])
    w.move(1, to: .stack(ws: 0, column: 0, row: 0), area: area)
    #expect(order(w) == [[1, 2], [3]])
    w.move(1, to: .column(ws: 3, index: 0), area: area)
    #expect(order(w) == [[2], [3]] && order(w, 3) == [[1]])
    #expect(w.active == 0)
    w.move(2, to: .stack(ws: 0, column: 1, row: 0), area: area)
    #expect(order(w) == [[2, 3]])
}

@Test func stackedWindowsShareTheHeight() {
    var w = world([1, 2])
    w.move(1, to: .stack(ws: 0, column: 1, row: 0), area: area)
    let f = w.stripFrames(0, area: area)
    #expect(f[1] == CGRect(x: 0, y: 0, width: 1776, height: 549))
    #expect(f[2] == CGRect(x: 0, y: 561, width: 1776, height: 549))
}

@Test func rowFocusLeavesTheStackAtItsEnds() {
    var w = world([1, 2])
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    w.focusRowOrWorkspace(by: -1)
    #expect(w.focused == 1 && w.active == 0)
    w.focusRowOrWorkspace(by: -1)
    #expect(w.active == 4)
}

@Test func closingFocusesTheLeftNeighbour() {
    var w = world([1, 2, 3])
    w.forget(3, area: area)
    #expect(w.focused == 2)
    #expect(w.workspaces[0].viewX == 1788)
    w.forget(1, area: area)
    #expect(w.focused == 2)
    #expect(w.workspaces[0].viewX == 0)
}

@Test func floatingRoundTrip() {
    var w = world([1, 2])
    w.toggleFloating(2, area: area)
    #expect(w.focused == 2 && w.workspaces[0].floating == [2])
    w.toggleFloating(2, area: area)
    #expect(order(w) == [[1], [2]] && w.focused == 2)
    #expect(w.workspaces[0].columns[1].width == 1 && w.workspaces[0].viewX == 1788)
}

@Test func hiddenWindowsComeBackWhereTheyWere() {
    var w = world([1, 2, 3, 4], width: 0.5)
    w.workspaces[0].columns[1].width = 0.75
    let before = order(w)
    for id: WindowID in [4, 2, 1] { w.setAside(id, area: area) }
    #expect(order(w) == [[3]])
    for id in ([1, 4, 2] as [WindowID]).sorted(by: { w.returnOrder($0) < w.returnOrder($1) }) {
        let back = w.bringBack(id, focus: false, area: area)
        #expect(back)
    }
    #expect(order(w) == before && w.workspaces[0].columns[1].width == 0.75)
    #expect(w.focused == 3)
    let again = w.bringBack(9, focus: false, area: area)
    #expect(!again)
}

@Test func sendKeepsWidth() {
    var w = world([1], width: 0.5)
    w.send(1, to: 2, area: area)
    #expect(w.workspaces[0].isEmpty && w.workspaces[2].columns[0].width == 0.5)
}

@Test func tabSwitchKeepsThePlace() {
    var w = world([1, 2])
    w.replace(1, with: 9)
    #expect(order(w) == [[9], [2]])
}

@Test func springLandsWithoutOvershoot() {
    var s = Spring(0)
    s.go(to: 100, at: 0, fling: 0)
    #expect(s.value(at: 0) == 0)
    #expect((0..<100).allSatisfy { s.value(at: Double($0) / 100) <= 100 })
    #expect(s.settled(at: 1, within: 0.25))
}

@Test(arguments: [0, 200, 2_000, 10_000, 60_000, -5_000]) func noFlingEverBounces(speed: Double) {
    for start in [0.0, 60, 99, 100] {
        var s = Spring(start)
        s.go(to: 100, at: 0, fling: speed)
        let path = (0...200).map { s.value(at: Double($0) / 200) }
        #expect(path.allSatisfy { $0 >= start - 1e-9 && $0 <= 100 + 1e-9 })
        #expect(zip(path, path.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 })
    }
}

@Test func swipeStopsAtTheNextColumn() {
    var w = world([1, 2, 3, 4])
    w.focusColumn(by: -2, area: area)
    #expect(w.swipeReach(area: area) == 0...3576)
}

@Test func springKeepsItsSpeedWhenRedirected() {
    var s = Spring(0)
    s.go(to: 100, at: 0)
    let v = s.velocity(at: 0.05), x = s.value(at: 0.05)
    s.go(to: -50, at: 0.05)
    #expect(abs(s.velocity(at: 0.05) - v) < 1e-6 && abs(s.value(at: 0.05) - x) < 1e-6)
}

private func touches(_ n: Int, _ x: Double, _ y: Double) -> [SwipeRecognizer.Touch] {
    (0..<n).map { .init(id: Int32($0), x: x + Double($0) * 0.1, y: y) }
}

@Test func threeFingerSwipe() {
    var r = SwipeRecognizer()
    #expect(r.feed(touches(3, 0.5, 0.5), at: 0) == [.prepare])
    #expect(r.feed(touches(3, 0.45, 0.5), at: 0.05) == [.began(fingers: 3, axis: .horizontal)])
    guard case let .moved(d)? = r.feed(touches(3, 0.40, 0.5), at: 0.06).first else { Issue.record("no move"); return }
    #expect(abs(d + 0.05) < 1e-9)
    guard case let .ended(v)? = r.feed([], at: 0.07).first else { Issue.record("no end"); return }
    #expect(v < -2)
}

@Test func aFastFlickDoesNotWait() {
    var r = SwipeRecognizer()
    _ = r.feed(touches(3, 0.5, 0.5), at: 0)
    #expect(r.feed(touches(3, 0.4, 0.5), at: 0.01) == [.began(fingers: 3, axis: .horizontal)])
}

@Test func threeFingersWaitForTheFourth() {
    var r = SwipeRecognizer()
    _ = r.feed(touches(3, 0.4, 0.3), at: 0)
    #expect(r.feed(touches(3, 0.4, 0.34), at: 0.02) == [])
    _ = r.feed(touches(4, 0.4, 0.35), at: 0.03)
    _ = r.feed(touches(4, 0.4, 0.36), at: 0.05)
    #expect(r.feed(touches(4, 0.4, 0.40), at: 0.08) == [.began(fingers: 4, axis: .vertical)])
}

@Test func aLateFourthFingerTurnsAWorkspaceSwipeIntoTheOverview() {
    var r = SwipeRecognizer()
    _ = r.feed(touches(3, 0.4, 0.3), at: 0)
    #expect(r.feed(touches(3, 0.4, 0.34), at: 0.05) == [.began(fingers: 3, axis: .vertical)])
    _ = r.feed(touches(3, 0.4, 0.38), at: 0.07)
    #expect(r.feed(touches(4, 0.4, 0.40), at: 0.09) == [.began(fingers: 4, axis: .vertical)])
    guard case .moved? = r.feed(touches(4, 0.4, 0.45), at: 0.10).first else { Issue.record("no move"); return }
}

@Test func anExtraFingerLongIntoASwipeIsIgnored() {
    var r = SwipeRecognizer()
    _ = r.feed(touches(3, 0.4, 0.3), at: 0)
    _ = r.feed(touches(3, 0.4, 0.34), at: 0.05)
    _ = r.feed(touches(3, 0.4, 0.6), at: 0.2)
    guard case .moved? = r.feed(touches(4, 0.4, 0.62), at: 0.25).first else { Issue.record("changed gesture"); return }
}

@Test func aFingerLosingContactForAMomentDoesNotEndTheSwipe() {
    var r = SwipeRecognizer()
    _ = r.feed(touches(4, 0.4, 0.3), at: 0)
    _ = r.feed(touches(4, 0.4, 0.34), at: 0.05)
    #expect(r.feed(touches(3, 0.4, 0.36), at: 0.06) == [])
    guard case .moved? = r.feed(touches(4, 0.4, 0.38), at: 0.08).first else { Issue.record("ended"); return }
    #expect(r.feed(touches(3, 0.4, 0.40), at: 0.10) == [])
    guard case .ended? = r.feed(touches(3, 0.4, 0.40), at: 0.16).first else { Issue.record("never ended"); return }
}

@Test func twoFingersAreLeftToTheApp() {
    var r = SwipeRecognizer()
    #expect(r.feed(touches(2, 0.4, 0.3), at: 0).isEmpty)
    #expect(r.feed(touches(2, 0.6, 0.3), at: 0.1).isEmpty)
}

@Test func pausingBeforeLiftingIsNotAFling() {
    var r = SwipeRecognizer()
    _ = r.feed(touches(3, 0.5, 0.5), at: 0)
    _ = r.feed(touches(3, 0.4, 0.5), at: 0.05)
    _ = r.feed(touches(3, 0.3, 0.5), at: 0.07)
    _ = r.feed(touches(3, 0.3, 0.5), at: 0.3)
    #expect(r.feed([], at: 0.31) == [.ended(velocity: 0)])
}

@Test func aHiddenStackComesBackInOrder() {
    var w = world([1, 2, 3])
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    let before = order(w)
    for id: WindowID in [2, 1] { w.setAside(id, area: area) }
    for id in [WindowID(1), 2].sorted(by: { w.returnOrder($0) < w.returnOrder($1) }) { _ = w.bringBack(id, focus: false, area: area) }
    #expect(order(w) == before)
}

@Test func stackingAgainStillLeavesRoomForEveryone() {
    var w = world([1, 2])
    w.minHeights = [1: 700, 2: 700]
    w.move(2, to: .stack(ws: 0, column: 0, row: 1), area: area)
    #expect(w.stripFrames(0, area: area).values.allSatisfy { $0.maxY <= area.height })
}

@Test func aFloatingWindowCanBeDroppedOnAColumn() {
    var w = world([1])
    w.insert(9, workspace: 1, floats: true, focus: false, area: area)
    w.move(9, to: .stack(ws: 0, column: 0, row: 0), area: area)
    #expect(w.workspaces[0].floating == [9] && w.workspaces[1].isEmpty)
}

@Test func aDropOnAColumnThatIsGoneChangesNothing() {
    var w = world([1, 2])
    let before = w
    w.move(1, to: .stack(ws: 0, column: 5, row: 0), area: area)
    #expect(w == before)
}

@Test func swipingToAColumnWiderThanTheScreenFocusesIt() {
    var w = world([1, 2])
    w.minWidths[2] = area.width + 200
    w.focus(1, area: area)
    w.swipe(by: 1, area: area)
    #expect(w.focused == 2)
}

@Test func everySwipeMovesAWholeColumn() {
    // The layout this was reported with: full, half, one that can't grow, three quarters.
    var w = world([1, 2, 3, 4], width: 0.5)
    w.workspaces[0].columns[0].width = 1
    w.workspaces[0].columns[3].width = 0.75
    w.maxWidths = [3: 757]
    w.focus(1, area: area)
    var stops: [CGFloat] = [w.workspaces[0].viewX], focus = [w.focused]
    for _ in 1...3 { w.swipe(by: 1, area: area); stops.append(w.workspaces[0].viewX); focus.append(w.focused) }
    #expect(focus == [1, 2, 3, 4])
    #expect(zip(stops, stops.dropFirst()).allSatisfy { $1 - $0 > 300 })
    for _ in 1...3 { w.swipe(by: -1, area: area) }
    #expect(w.focused == 1 && w.workspaces[0].viewX == 0)
}

@Test func swipesMoveTheFocusWhenEverythingFits() {
    var w = world([1, 2], width: 0.5)
    w.focus(1, area: area)
    w.swipe(by: 1, area: area)
    #expect(w.focused == 2 && w.workspaces[0].viewX == 0)
}
