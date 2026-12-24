import CoreGraphics
import Testing
@testable import TissueManager

/// The ring gives way to a popover only where the popover crosses it.
@Test func ringIsCutOnlyByWhatCrossesIt() {
    let window = CGRect(x: 100, y: 100, width: 400, height: 300)
    let inside = CGRect(x: 200, y: 200, width: 50, height: 50)
    let across = CGRect(x: 60, y: 200, width: 120, height: 80)
    let elsewhere = CGRect(x: 600, y: 200, width: 50, height: 50)
    let larger = window.insetBy(dx: -20, dy: -20)
    #expect(Border.cuts(for: [inside, window, elsewhere], around: window).isEmpty)
    #expect(Border.cuts(for: [inside, across, larger], around: window) == [across, larger])
}
