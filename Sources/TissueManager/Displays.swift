import AppKit

/// The main display, which is the one we manage, and the others, which we leave alone. Top-left origin.
struct Displays: Equatable {
    let main: CGRect
    let others: [CGRect]

    init(main: CGRect, others: [CGRect]) { (self.main, self.others) = (main, others) }

    static var current: Displays {
        let screens = NSScreen.screens, top = screens.first?.frame.maxY ?? 0
        let frames = screens.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        return Displays(main: frames.first ?? .zero, others: Array(frames.dropFirst()))
    }

    /// Mostly on another display.
    func isElsewhere(_ window: CGRect) -> Bool {
        let middle = CGPoint(x: window.midX, y: window.midY)
        return !main.contains(middle) && others.contains { $0.contains(middle) }
    }

    /// Where a window waits out of sight. One pixel of it stays on the main display, because macOS drags windows that
    /// are entirely outside back in, and the rest hangs over the edge
    /// where the least of it shows on another display.
    func park(_ window: CGRect) -> CGRect {
        let right = CGRect(origin: CGPoint(x: main.maxX - 1, y: window.minY), size: window.size)
        let left = CGRect(origin: CGPoint(x: main.minX + 1 - window.width, y: window.minY), size: window.size)
        let below = CGRect(origin: CGPoint(x: main.maxX - 1, y: main.maxY - 1), size: window.size)
        func spill(_ spot: CGRect) -> CGFloat {
            others.map { $0.intersection(spot) }.reduce(0) { $0 + $1.width * $1.height }
        }
        return [right, left, below].min { spill($0) < spill($1) }!
    }
}
