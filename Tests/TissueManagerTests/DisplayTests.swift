import CoreGraphics
import Testing
@testable import TissueManager

private let main = CGRect(x: 0, y: 0, width: 1800, height: 1169)
private let window = CGRect(x: 100, y: 47, width: 900, height: 1000)

private func parked(_ others: CGRect...) -> CGRect { Displays(main: main, others: others).park(window) }

@Test func hiddenWindowsHangOverAFreeEdge() {
    let right = CGRect(x: 1800, y: 0, width: 1920, height: 1080), left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    #expect(parked().minX == 1799)
    #expect(parked(right).minX == -899)
    #expect(parked(left).minX == 1799)
    for spot in [parked(), parked(right), parked(left), parked(left, right)] { #expect(spot.intersects(main)) }
}

@Test func onlyWindowsOnOtherDisplaysAreElsewhere() {
    let d = Displays(main: main, others: [CGRect(x: 1800, y: 0, width: 1920, height: 1080)])
    #expect(!d.isElsewhere(window) && d.isElsewhere(window.offsetBy(dx: 1900, dy: 0)))
    // Hanging off an edge with no display there is still ours.
    #expect(!d.isElsewhere(window.offsetBy(dx: -1500, dy: 0)))
}

@Test func betweenTwoLevelDisplaysHiddenWindowsGoBelow() {
    let right = main.offsetBy(dx: 1800, dy: 0), left = main.offsetBy(dx: -1800, dy: 0)
    let spot = parked(left, right).intersection(right)
    #expect(spot.height <= 1)
}
