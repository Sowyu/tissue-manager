import Testing
@testable import TissueManager

/// Moves fingers from rest over a quarter of a second and says how the swipe began, if it did.
private func begins(_ moves: [(x: Double, y: Double)]) -> SwipeRecognizer.Event? {
    var recognizer = SwipeRecognizer(), out: [SwipeRecognizer.Event] = []
    for step in 0...30 {
        let share = max(0, Double(step - 6)) / 24
        out += recognizer.feed(moves.enumerated().map { .init(id: Int32($0), x: 0.3 + $1.x * share, y: 0.5 + $1.y * share) }, at: Double(step) / 100)
    }
    return out.first { if case .began = $0 { true } else { false } }
}

@Test func fingersMovingTogetherBeginASwipe() {
    #expect(begins(Array(repeating: (0.2, 0), count: 3)) == .began(fingers: 3, axis: .horizontal))
    #expect(begins(Array(repeating: (0, 0.2), count: 4)) == .began(fingers: 4, axis: .vertical))
}

@Test func spreadingIsNotASwipe() {
    #expect(begins([(0, 0.2), (0, 0.2), (0, 0.2), (0, -0.2)]) == nil)
}

/// The pad is wider than tall, so 35 degrees on the pad is fewer shares of its width than of its height.
@Test func aSwipeMoreSidewaysThanUpIsSideways() {
    #expect(begins(Array(repeating: (0.164 / 1.6, 0.115), count: 3)) == .began(fingers: 3, axis: .horizontal))
}

/// Flicks four times in a row and counts the swipes that come out, each ending at some speed.
private func swipes(contact: Int, pause: Int, resting: Int) -> Int {
    var recognizer = SwipeRecognizer(), ended = 0, time = 0.0
    func hand(_ n: Int, _ x: Double) -> [SwipeRecognizer.Touch] { (0..<n).map { .init(id: Int32($0), x: x + Double($0) * 0.1, y: 0.5) } }
    for _ in 1...4 {
        for step in 0..<contact { time += 0.008; ended += recognizer.feed(hand(3, 0.6 - 0.012 * Double(step)), at: time).filter(\.isEnd).count }
        for _ in 0..<pause { time += 0.008; ended += recognizer.feed(hand(resting, 0.45), at: time).filter(\.isEnd).count }
    }
    return ended
}

private extension SwipeRecognizer.Event {
    var isEnd: Bool { if case let .ended(v) = self { abs(v) > 0.3 } else { false } }
}

@Test(arguments: Array(4...20), [0, 1, 2]) func fourSwipesAreFourSwipes(contact: Int, resting: Int) {
    #expect(swipes(contact: contact, pause: 8, resting: resting) == 4)
}
