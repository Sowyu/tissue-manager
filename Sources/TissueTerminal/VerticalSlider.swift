import AppKit

/// Slides a view up out of its window and back down. Core Animation runs the motion in the render server, so it stays
/// at the display's full rate while the main thread is busy, and glass moves without rendering itself again.
@MainActor
final class VerticalSlider {
    let view: NSView
    /// How far up the view has to go to be out of sight.
    var travel: CGFloat = 0

    private static let duration: CFTimeInterval = 0.2
    private static let easeOut = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
    private static let easeIn = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.8, 0.4)
    private static let offsetKey = "transform.translation.y"
    private static let animationKey = "slide"
    private var isOut = true
    /// Counts slides, so one that was turned around can tell it is no longer the latest.
    private var latestSlide = 0

    init(view: NSView) { self.view = view }

    func slideIn() {
        slide(to: 0, timing: Self.easeOut)
        isOut = false
    }

    /// `completion` is skipped when another slide takes over on the way.
    func slideOut(completion: @escaping () -> Void) {
        CATransaction.begin()
        let thisSlide = latestSlide + 1
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.latestSlide == thisSlide else { return }
                completion()
                self.view.layer?.removeAnimation(forKey: Self.animationKey)
            }
        }
        slide(to: travel, timing: Self.easeIn)
        CATransaction.commit()
        isOut = true
    }

    /// Where the view is on screen right now, so a slide can turn around midway without a jump.
    private var currentOffset: CGFloat {
        guard let layer = view.layer, layer.animation(forKey: Self.animationKey) != nil else { return isOut ? travel : 0 }
        return layer.presentation()?.value(forKeyPath: Self.offsetKey) as? CGFloat ?? 0
    }

    private func slide(to end: CGFloat, timing: CAMediaTimingFunction) {
        latestSlide += 1
        let animation = CABasicAnimation(keyPath: Self.offsetKey)
        animation.fromValue = currentOffset
        animation.toValue = end
        animation.duration = Self.duration
        animation.timingFunction = timing
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        // The view's own position never changes, so the end of a slide out is held until the window is gone.
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = end == 0
        view.layer?.add(animation, forKey: Self.animationKey)
    }
}
