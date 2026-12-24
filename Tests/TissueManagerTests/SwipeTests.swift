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
