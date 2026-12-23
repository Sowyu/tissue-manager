import QuartzCore

/// A critically damped spring in closed form: exact at any frame rate. It carries on at the speed it is handed, up to
/// the most it can take without shooting past its target, so it never bounces.
struct Spring {
    private(set) var target: Double
    private var a = 0.0, b = 0.0
    private var start = 0.0
    private static var omega: Double { 2 * Double.pi / Config.springResponse }

    init(_ value: Double) { target = value }

    func value(at t: Double) -> Double {
        let dt = max(0, t - start)
        return target + (a + b * dt) * exp(-Spring.omega * dt)
    }

    func velocity(at t: Double) -> Double {
        let dt = max(0, t - start)
        return (b - Spring.omega * (a + b * dt)) * exp(-Spring.omega * dt)
    }

    /// Heads for a new target from wherever it is now, keeping its speed. `fling` replaces that speed with a finger's,
    /// which only counts if it points at the target.
    mutating func go(to target: Double, at t: Double, fling: Double? = nil) {
        let x = value(at: t), away = x - target
        let speed = fling.map { $0 * away < 0 ? $0 : 0 } ?? velocity(at: t)
        self.target = target
        start = t
        a = away
        b = speed + Spring.omega * away
        // Opposite signs would carry it across the target and back.
        if a * b <= 0 { b = 0 }
    }

    mutating func jump(to value: Double) {
        target = value
        a = 0
        b = 0
    }

    func settled(at t: Double, within tolerance: Double) -> Bool {
        abs(value(at: t) - target) < tolerance && abs(velocity(at: t)) < tolerance * 20
    }
}
