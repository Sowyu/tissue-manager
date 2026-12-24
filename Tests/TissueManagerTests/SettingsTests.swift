import CoreGraphics
import Foundation
import Testing
@testable import TissueManager

private let area = CGRect(x: 12, y: 47, width: 1776, height: 1110)

@Test func settingsSurviveSaving() throws {
    var s = Settings()
    s.gap = 20
    s.shortcuts["overview"] = nil
    s.rules = [.init(bundle: "a.b", workspace: 2, floats: true)]
    #expect(Settings.decode(try JSONEncoder().encode(s)) == s)
}

@Test func missingSettingsStartAtTheirDefault() {
    let s = Settings.decode(Data(#"{"gap": 20}"#.utf8))
    #expect(s.gap == 20 && s.workspaceCount == 5 && s.shortcuts == Shortcut.defaults)
    #expect(Settings.decode(Data("nonsense".utf8)).gap == Settings().gap)
}

@Test func everyCommandHasItsOwnNameAndKeys() {
    let all = Command.views + Command.windows + Command.workspaces(9)
    #expect(Set(all.map(\.id)).count == all.count)
    let bound = all.compactMap { Shortcut.defaults[$0.id] }
    #expect(Set(bound).count == bound.count)
    #expect(bound.count == all.count)
}

@Test func rulesMatchByAppAndTitle() {
    var s = Settings()
    s.rules = [.init(appName: "java", title: "minecraft", floats: true), .init(bundle: "x.y", workspace: 4)]
    #expect(s.rule(bundle: nil, appName: "Java", title: "Minecraft 1.21")?.floats == true)
    #expect(s.rule(bundle: nil, appName: "Java", title: "Launcher") == nil)
    #expect(s.rule(bundle: "x.y", appName: "Y", title: "")?.workspace == 4)
}

@Test func fewerWorkspacesKeepEveryWindow() {
    var w = World()
    w.insert(1, workspace: 0, floats: false, focus: false, area: area)
    w.insert(2, workspace: 3, floats: false, focus: true, area: area)
    w.insert(3, workspace: 4, floats: true, focus: false, area: area)
    w.setCount(3, area: area)
    #expect(w.workspaces.count == 3 && w.active == 2)
    #expect(w.workspaces[2].columns.map(\.windows) == [[2]] && w.workspaces[2].floating == [3])
    w.setCount(6, area: area)
    #expect(w.workspaces.count == 6 && w.workspaces[5].isEmpty)
}

@Test func swipeFingersCanBeSwapped() {
    var r = SwipeRecognizer()
    r.swipeFingers = 4
    r.overviewFingers = 3
    func touches(_ n: Int, _ y: Double) -> [SwipeRecognizer.Touch] { (0..<n).map { .init(id: Int32($0), x: 0.3 + Double($0) * 0.1, y: y) } }
    _ = r.feed(touches(3, 0.3), at: 0)
    #expect(r.feed(touches(3, 0.35), at: 0.05) == [.began(fingers: 3, axis: .vertical)])
}

@Test func oneBadSettingDoesNotCostTheOthers() {
    let settings = Settings.decode(Data(#"{"gap": 20, "glide": "fast", "rules": 7}"#.utf8))
    #expect(settings.gap == 20 && settings.glide == Settings().glide && settings.rules.isEmpty)
}
