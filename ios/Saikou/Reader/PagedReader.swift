import SaikouShared
import UIKit

/// The paged viewer: one screen per item, side by side or one under the other. An item is a page, a half
/// of a wide one, or two pages.
///
/// `index` is the item the reader is on. It changes when a turn starts, so taps that come faster than
/// the animation each turn one page. New chapters wait until nothing moves, and the reader is then put
/// back on the item it was on, wherever the new list has it.
final class PagedReader: UIScrollView, UIScrollViewDelegate, PageViewer {
    private unowned let model: ReaderModel
    private let vertical: Bool
    private let reversed: Bool
    /// In the order of the screen: a right to left chapter starts at the right end.
    private var items: [ReaderItem] = []
    private var pages: [ReaderPage] = []
    private var index = 0
    private var reported: ReaderItem.Key?
    private var views: [ReaderItem.Key: UIView] = [:]
    private var shown: ViewerChapters?
    private var waiting: ViewerChapters?
    private var extent = CGSize.zero
    /// Whether the last move was on in the chapter, not back.
    private var forward = true
    private var taps: ReaderTaps?
    private lazy var glide = Glide(self) { [unowned self] in settle() }

    init(model: ReaderModel, mode: ReadingMode) {
        self.model = model
        vertical = mode == .vertical
        reversed = mode == .rightToLeft
        super.init(frame: .zero)
        delegate = self
        isPagingEnabled = true
        isDirectionalLockEnabled = true
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        scrollsToTop = false
        taps = ReaderTaps(self, model: model, zoomed: { [unowned self] in current?.isZoomed == true },
                          zoom: { [unowned self] in current?.toggleZoom(at: convert($0, to: current)) })
    }

    required init?(coder: NSCoder) { nil }

    private var current: ZoomPageView? { items.indices.contains(index) ? views[items[index].key] as? ZoomPageView : nil }
    private var idle: Bool { !isDragging && !isDecelerating && !glide.isMoving }

    // MARK: Showing chapters

    func show(_ chapters: ViewerChapters) {
        guard idle else { waiting = chapters; return }
        waiting = nil
        shown = chapters
        let previous = items.indices.contains(index) ? items[index] : nil
        let list = list(chapters)
        pages = list.flatMap(\.pages)
        items = reversed ? list.reversed() : list
        // The card on screen may be gone because its chapter has loaded: go on to that chapter.
        let landing = ChapterTransitionLandingKt.pageAfterRemovedTransition(shown: previous?.value, items: list.map(\.value), chapters: chapters)
        let key = landing?.key ?? previous?.key
        // The pages may be paired or split in another way than before.
        index = items.firstIndex { $0.key == key }
            ?? (landing ?? previous?.page).flatMap { page in items.firstIndex { $0.shows(page) } }
            ?? chapters.currChapter.pages.flatMap { pages in items.firstIndex { $0.page === pages.first } } ?? 0
        place()
        report(byReader: false)
    }

    private func list(_ chapters: ViewerChapters) -> [ReaderItem] {
        let images = model.images, two = model.two, shift = model.settings.shifted
        return ReaderItem.list(chapters, showsTransition: model.settings.card) { pages in
            if two { return ReaderItem.spreads(pages, shift: shift, isWide: images.isWide) }
            if case .halves = images.look.wide { return ReaderItem.halves(pages, isWide: images.isWide) }
            return pages
        }
    }

    /// A page that turns out wide is split, or stands alone.
    func resized() {
        guard let shown, waiting == nil else { return }
        let keys = list(shown).map(\.key)
        if keys != (reversed ? items.reversed() : items).map(\.key) { show(shown) }
    }

    func move(to page: ReaderPage) {
        guard let target = items.firstIndex(where: { $0.key == page.key }) ?? items.firstIndex(where: { $0.shows(page) }) else { return }
        // A neighbour slides in; anything further would race past the pages between.
        let near = abs(target - index) == 1 && extent != .zero
        index = target
        if near { turn() } else { place() }
        report(byReader: false)
    }

    func refresh() {
        backgroundColor = model.settings.backdrop
        for view in views.values {
            view.setNeedsUpdateProperties()
            view.setNeedsLayout()
        }
        if let shown { show(waiting ?? shown) }
    }

    /// Puts the scroll view on `index` without moving through anything.
    private func place() {
        glide.stop()
        contentSize = vertical ? CGSize(width: bounds.width, height: bounds.height * CGFloat(items.count))
            : CGSize(width: bounds.width * CGFloat(items.count), height: bounds.height)
        contentOffset = offset(index)
        setNeedsLayout()
    }

    private func offset(_ index: Int) -> CGPoint {
        vertical ? CGPoint(x: 0, y: CGFloat(index) * bounds.height) : CGPoint(x: CGFloat(index) * bounds.width, y: 0)
    }

    /// The item nearest to `offset`.
    private func position(_ offset: CGPoint) -> Int {
        let share = vertical ? offset.y / max(1, bounds.height) : offset.x / max(1, bounds.width)
        return min(max(0, Int(share.rounded())), max(0, items.count - 1))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if bounds.size != extent {
            extent = bounds.size
            place()
        }
        let first = vertical ? bounds.minY / bounds.height : bounds.minX / bounds.width
        let near = (Int(first.rounded(.down))...Int(first.rounded(.up)))
        let wanted = Set((index - 1...index + 1)).union(near).filter(items.indices.contains)
        let keys = Set(wanted.map { items[$0].key })
        for (key, view) in views where !keys.contains(key) {
            view.removeFromSuperview()
            views[key] = nil
        }
        let settings = model.settings
        let safe = settings.fullscreen && !settings.cutout ? window?.safeAreaInsets ?? .zero : .zero
        for i in wanted {
            let item = items[i]
            let view = views[item.key] ?? make(item)
            view.frame = CGRect(origin: offset(i), size: bounds.size)
            (view as? ZoomPageView)?.insets = UIEdgeInsets(top: safe.top, left: safe.left, bottom: 0, right: safe.right)
            (view as? ZoomPageView)?.entered = i == index ? forward : nil
        }
    }

    private func make(_ item: ReaderItem) -> UIView {
        let view: UIView = if let transition = item.transition { TransitionView(transition, model: model) }
            else { ZoomPageView((reversed ? item.pages.reversed() : item.pages).map(model.images.slot), model: model) }
        views[item.key] = view
        addSubview(view)
        return view
    }

    // MARK: Turning

    func perform(_ action: TapAction) {
        let step: Int
        switch action {
        case .next: step = reversed ? -1 : 1
        case .prev: step = reversed ? 1 : -1
        case .left: step = -1
        case .right: step = 1
        default: return model.send(ReaderEventToggleMenu.shared)
        }
        guard items.indices.contains(index + step) else { return }
        if model.settings.pansWide, current?.pan(right: step > 0) == true { return }
        index += step
        turn()
        report(byReader: true)
    }

    func page(at point: CGPoint) -> ReaderPage? { current.map { $0.page(at: convert(point, to: $0)) } }

    private func turn() {
        if model.settings.animates { return glide.move(to: offset(index)) }
        glide.stop()
        contentOffset = offset(index)
        settle()
    }

    private func settle() {
        for (key, view) in views where !items.indices.contains(index) || key != items[index].key {
            (view as? ZoomPageView)?.resetZoom(animated: false)
        }
        if let waiting { show(waiting) }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { glide.stop() }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        index = position(targetContentOffset.pointee)
        report(byReader: true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) { if !willDecelerate { arrived() } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { arrived() }

    private func arrived() {
        index = position(contentOffset)
        report(byReader: true)
        settle()
    }

    /// Tells the model which item the reader is on, once for each one.
    private func report(byReader: Bool) {
        guard items.indices.contains(index) else { return }
        let item = items[index]
        let place = reversed ? items.count - 1 - index : index
        let before = (reversed ? items.reversed() : items).prefix(place).reduce(0) { $0 + $1.pages.count }
        model.images.focus(pages, visible: before..<before + item.pages.count, window: model.state.preload, step: model.two ? 2 : 1)
        guard item.key != reported else { return }
        if let reported, let from = items.firstIndex(where: { $0.key == reported }) { forward = (index > from) != reversed }
        reported = item.key
        setNeedsLayout()
        model.reached(item, byReader: byReader)
    }
}
