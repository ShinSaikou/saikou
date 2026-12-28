import SaikouShared
import UIKit

/// What a viewer shows: a page, or the card between two chapters. `key` stays the same when the
/// chapters are loaded again, so a viewer can find its place in a new list.
struct ReaderItem {
    enum Key: Hashable {
        case page(chapter: Int64, index: Int)
        case gap(Int64, Int64)
    }

    let key: Key
    let value: Any
    var page: ReaderPage? { value as? ReaderPage }
    var transition: ChapterTransition? { value as? ChapterTransition }

    init(_ value: Any) {
        self.value = value
        if let page = value as? ReaderPage {
            key = page.key
        } else {
            let transition = value as! ChapterTransition
            let from = transition.from.chapter.id
            let to = transition.to?.chapter.id ?? (transition is ChapterTransition.Next ? .max : .min)
            // The card is the same one seen from either chapter.
            key = .gap(min(from, to), max(from, to))
        }
    }

    /// The items of `chapters` in reading order.
    static func list(_ chapters: ViewerChapters, showsTransition: Bool) -> [ReaderItem] {
        ViewerItemsKt.viewerItems(chapters: chapters, forceTransition: showsTransition,
                                  adjacentItems: { $0 }, currentItems: { $0 }).items.map(ReaderItem.init)
    }
}

extension ReaderPage {
    var key: ReaderItem.Key { .page(chapter: chapter.chapter.id, index: Int(index)) }
}

/// The view side of the reader, paged or a long strip. The model tells it what to show and hears back
/// which item the reader is on.
@MainActor protocol PageViewer: UIView {
    func show(_ chapters: ViewerChapters)
    func move(to page: ReaderPage)
    /// A setting that changes the look or the items was changed.
    func refresh()
    /// What a tap on a zone does, for the keys of a keyboard too.
    func perform(_ action: TapAction)
    /// The page at `point`, for the menu of a page that is held.
    func page(at point: CGPoint) -> ReaderPage?
}

/// Taps on a viewer, and holding a page. A tap that turns the page acts at once; only where a tap
/// opens the menu, or on a zoomed page, does it wait to see whether it was the first half of a double tap.
@MainActor final class ReaderTaps: NSObject, UIGestureRecognizerDelegate {
    private unowned let model: ReaderModel
    private unowned let view: UIScrollView & PageViewer
    private let zoomed: () -> Bool
    private let zoom: (CGPoint) -> Void
    private let quick = UITapGestureRecognizer()
    private let single = UITapGestureRecognizer()
    private let double = UITapGestureRecognizer()
    private let hold = UILongPressGestureRecognizer()
    /// Whether a tap may land while the view still moves. Otherwise it only stops the movement.
    var whileMoving = true

    init(_ view: UIScrollView & PageViewer, model: ReaderModel, zoomed: @escaping () -> Bool, zoom: @escaping (CGPoint) -> Void) {
        self.view = view
        self.model = model
        self.zoomed = zoomed
        self.zoom = zoom
        super.init()
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        quick.addTarget(self, action: #selector(tapped))
        single.addTarget(self, action: #selector(tapped))
        double.addTarget(self, action: #selector(doubleTapped))
        hold.addTarget(self, action: #selector(held))
        for recognizer in [quick, single, double, hold] {
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
        }
    }

    /// What a tap at `point` does. The point is on the view around the scroll view, which stays put
    /// while the pages move under the finger.
    private func action(_ point: CGPoint) -> TapAction {
        let frame = view.frame
        return model.action(at: CGPoint(x: (point.x - frame.minX) / max(1, frame.width), y: (point.y - frame.minY) / max(1, frame.height)))
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if touch.view is UIControl || (!whileMoving && view.isDecelerating) { return false }
        if recognizer === hold { return true }
        if model.settings.mode.isStrip, !model.settings.doubleTap { return recognizer === quick }
        let waits = zoomed() || action(touch.location(in: view.superview)) == .menu
        return waits != (recognizer === quick)
    }

    /// A tap that waited for a second one must not cancel the swipe or tap that came instead.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer !== hold && other !== hold
    }

    @objc private func tapped(_ sender: UITapGestureRecognizer) {
        view.perform(action(sender.location(in: view.superview)))
    }

    @objc private func doubleTapped(_ sender: UITapGestureRecognizer) { zoom(sender.location(in: view)) }

    @objc private func held(_ sender: UILongPressGestureRecognizer) {
        guard sender.state == .began, let page = view.page(at: sender.location(in: view)) else { return }
        model.hold(page)
    }
}
