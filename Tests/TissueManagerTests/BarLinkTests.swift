import CoreGraphics
import Testing
@testable import TissueManager

@Test func barShowsOneIconPerApp() {
    let area = CGRect(x: 12, y: 47, width: 1776, height: 1110)
    var w = World()
    for id: WindowID in 1...3 { w.insert(id, workspace: 1, floats: false, focus: true, area: area) }
    let names: [WindowID: String] = [1: "a", 2: "b", 3: "a"]
    let u = BarLink.update(world: w) { names[$0] }
    #expect(u.active == 2 && u.workspaces.map(\.windows) == [0, 3, 0, 0, 0])
    #expect(u.apps.map(\.bundle) == ["a", "b"] && u.apps.map(\.window) == [3, 2] && u.apps.map(\.focused) == [true, false])
}
