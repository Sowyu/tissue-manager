import Foundation

/// Turns raw finger positions into swipes. Pure logic, fed one trackpad frame at a time.
struct SwipeRecognizer {
    struct Touch { var id: Int32; var x: Double; var y: Double }

    enum Axis { case horizontal, vertical }
    enum Event: Equatable {
        /// Enough fingers are down that a swipe may follow; a good moment to take snapshots.
        case prepare
        /// May come again mid-swipe, when a late finger turns it into the overview.
        case began(fingers: Int, axis: Axis)
        /// Total travel so far along the axis, as a share of the trackpad's width or height. Right and up are positive.
        case moved(Double)
        /// Speed at lift-off, per second, in the same unit.
        case ended(velocity: Double)
    }

    private enum State { case idle, watching, swiping(Int, Axis), ignoring }

    /// Travel before a swipe commits: enough to be sure of its direction, and to let a slower finger land.
    private static let slop = 0.028
    /// Fingers never land together, so the count has to hold this long before it is believed. A clearly moving hand
    /// doesn't have to wait.
    private static let landing = 0.045, decisive = 0.075
    /// A finger that lands just after a swipe has started still counts, within this much time and travel.
    private static let lateFinger = (time: 0.35, travel: 0.22)
    /// How long a finger may lose contact mid-swipe without ending it.
    private static let lapse = 0.05
    /// Speed is measured over the last stretch of movement only, so a pause before lifting means no fling.
    private static let velocityWindow = 0.08
    /// Positions are shares of the pad, which is about this much wider than tall.
    private static let aspect = 1.5

    var swipeFingers = 3
    var overviewFingers = 4
    private var fewest: Int { min(swipeFingers, overviewFingers) }

    /// Nothing in progress, and too few fingers for that to change.
    func ignores(_ count: Int) -> Bool {
        if case .idle = state { count < fewest } else { false }
    }

    private var state = State.idle
    private var last: [Int32: Touch] = [:]
    private var travel = (x: 0.0, y: 0.0)
    /// Where each finger was when the hand landed.
    private var origins: [Int32: Touch] = [:]
    private var fingers = 0
    private var history: [(time: Double, travel: Double)] = []
    private var landedAt = 0.0, beganAt = 0.0
    /// Speed from landing until the swipe began.
    private var approach = 0.0
    private var lost: (at: Double, velocity: Double)?

    mutating func feed(_ touches: [Touch], at time: Double) -> [Event] {
        defer { last = Self.byID(touches) }
        // Average movement of the fingers present in both frames: one landing or lifting never makes a jump.
        let moved = touches.compactMap { t in last[t.id].map { (t.x - $0.x, t.y - $0.y) } }
        let n = Double(max(moved.count, 1))
        let dx = moved.reduce(0) { $0 + $1.0 } / n, dy = moved.reduce(0) { $0 + $1.1 } / n

        switch state {
        case .idle:
            guard touches.count >= fewest else { return [] }
            state = .watching
            travel = (0, 0)
            fingers = touches.count
            landedAt = time
            origins = Self.byID(touches)
            return [.prepare]

        case .watching:
            if touches.count < fewest { return flick(liftedAt: time) }
            // Fingers rarely land together: the count that matters is the highest seen before movement starts.
            if touches.count > fingers { fingers = touches.count; landedAt = time; travel = (0, 0); origins = Self.byID(touches) }
            travel.x += dx
            travel.y += dy
            let moved = max(abs(travel.x), abs(travel.y))
            guard moved > Self.slop, time - landedAt >= Self.landing || moved > Self.decisive else { return [] }
            let axis: Axis = abs(travel.x) * Self.aspect > abs(travel.y) ? .horizontal : .vertical
            guard !spreads(touches, axis), swipes(along: axis) else {
                state = .ignoring
                return []
            }
            return [begin(axis, at: time)]

        case let .swiping(count, axis):
            if touches.count < count {
                let since = lost ?? (time, velocity(at: time))
                lost = since
                guard touches.isEmpty || time - since.at > Self.lapse else { return [] }
                state = touches.count < fewest ? .idle : .ignoring
                return [.ended(velocity: since.velocity)]
            }
            lost = nil
            // It was going to be the overview all along.
            if touches.count == overviewFingers, count < overviewFingers, time - beganAt < Self.lateFinger.time,
               max(abs(travel.x), abs(travel.y)) < Self.lateFinger.travel {
                fingers = touches.count
                return [begin(.vertical, at: time)]
            }
            travel.x += dx
            travel.y += dy
            let t = axis == .horizontal ? travel.x : travel.y
            history.append((time, t))
            history.removeAll { time - $0.time > Self.velocityWindow }
            return [.moved(t)]

        case .ignoring:
            // One finger may well stay down between two quick swipes.
            if touches.count < fewest { state = .idle }
            return []
        }
    }

    private func swipes(along axis: Axis) -> Bool { fingers == swipeFingers || (fingers == overviewFingers && axis == .vertical) }

    /// The hand is up again before the swipe could begin. If it had clearly moved, it was a quick one and counts whole.
    private mutating func flick(liftedAt time: Double) -> [Event] {
        state = .idle
        let axis: Axis = abs(travel.x) * Self.aspect > abs(travel.y) ? .horizontal : .vertical
        let moved = axis == .horizontal ? travel.x : travel.y
        guard abs(moved) > Self.slop, swipes(along: axis) else { return [] }
        return [.began(fingers: fingers, axis: axis), .moved(moved), .ended(velocity: moved / max(time - landedAt, 0.02))]
    }

    private static func byID(_ touches: [Touch]) -> [Int32: Touch] { Dictionary(touches.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }

    /// Spreading or pinching: some finger goes clearly against the rest.
    private func spreads(_ touches: [Touch], _ axis: Axis) -> Bool {
        let way = axis == .horizontal ? travel.x : travel.y
        return touches.contains { t in
            guard let from = origins[t.id] else { return false }
            let own = axis == .horizontal ? t.x - from.x : t.y - from.y
            return own * way < 0 && abs(own) > Self.slop / 2
        }
    }

    private mutating func begin(_ axis: Axis, at time: Double) -> Event {
        state = .swiping(fingers, axis)
        // Movement counts from here, so the view starts from rest instead of skipping the slop.
        approach = (axis == .horizontal ? travel.x : travel.y) / max(time - landedAt, 0.02)
        travel = (0, 0)
        history = [(time, 0)]
        beganAt = time
        lost = nil
        return .began(fingers: fingers, axis: axis)
    }

    private func velocity(at time: Double) -> Double {
        let recent = history.filter { time - $0.time <= Self.velocityWindow }
        guard let first = recent.first, let last = recent.last, last.time - first.time > 0.004 else {
            // Over before there was time to measure it, unless the fingers had come to rest.
            return time - beganAt < 0.03 ? approach : 0
        }
        return (last.travel - first.travel) / (last.time - first.time)
    }
}
