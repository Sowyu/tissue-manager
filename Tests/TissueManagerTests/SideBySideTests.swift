import CoreGraphics
import Testing
@testable import TissueManager

private let tour = CGSize(width: 480, height: 520)

@Test(arguments: [CGSize(width: 1470, height: 880), CGSize(width: 1800, height: 1131), CGSize(width: 1280, height: 750)])
func settingsGoesLeftAndTheTourRight(screen: CGSize) {
    let room = CGRect(origin: CGPoint(x: 0, y: 33), size: screen), settings = CGRect(x: 300, y: 100, width: 720, height: 640)
    let p = SideBySide.places(settings: settings, movable: true, tour: tour, room: room)
    #expect(p.settings.x + 720 + 16 == p.tour.x && p.settings.x >= 10 && p.tour.x + 480 <= room.maxX - 10)
}

@Test func theTourFindsRoomBesideSettingsItCannotMove() {
    let room = CGRect(x: 0, y: 33, width: 1470, height: 880)
    func x(_ settingsX: CGFloat) -> CGFloat { SideBySide.places(settings: CGRect(x: settingsX, y: 100, width: 720, height: 640), movable: false, tour: tour, room: room).tour.x }
    #expect(x(100) == 836)
    #expect(x(700) == 204)
    // In the middle neither side has room, so it takes the roomier edge.
    #expect(x(360) == 980)
}
