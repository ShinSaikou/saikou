import UIKit

/// Moves a scroll view to a place over a few frames. A new place given on the way is where it ends
/// up; `setContentOffset(_:animated:)` can drop a move that starts during another one, and the reader
/// was then on a different page than the one on screen.
@MainActor final class Glide {
    private weak var view: UIScrollView?
    private let arrived: () -> Void
    private var link: CADisplayLink?
    private var start = CGPoint.zero
    private var since: CFTimeInterval = 0
    private(set) var target: CGPoint?

    init(_ view: UIScrollView, arrived: @escaping () -> Void) {
        self.view = view
        self.arrived = arrived
    }

    var isMoving: Bool { target != nil }

    func move(to point: CGPoint) {
        guard let view else { return }
        let far = abs(point.x - view.contentOffset.x) + abs(point.y - view.contentOffset.y) > 0.5
        guard far, !UIAccessibility.isReduceMotionEnabled else {
            stop()
            view.contentOffset = point
            return arrived()
        }
        start = view.contentOffset
        target = point
        since = CACurrentMediaTime()
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        target = nil
    }

    /// The content above was made taller or shorter by `height`.
    func shift(by height: CGFloat) {
        start.y += height
        target?.y += height
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let view, let target else { return stop() }
        let time = min(1, max(0, (link.targetTimestamp - since) / 0.25))
        let share = 1 - pow(1 - time, 3)
        if time < 1 {
            view.contentOffset = CGPoint(x: start.x + (target.x - start.x) * share, y: start.y + (target.y - start.y) * share)
        } else {
            stop()
            view.contentOffset = target
            arrived()
        }
    }
}
