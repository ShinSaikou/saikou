import SaikouShared
import UIKit

/// The long strip: every page at the full width, one under the other, scrolled freely.
///
/// A page's height is a guess until its size is known. Whenever heights or chapters change, the
/// scroll position is moved by as much as the content above it, so nothing on screen jumps.
final class StripReader: UIScrollView, UIScrollViewDelegate, PageViewer {
    private unowned let model: ReaderModel
    private let gaps: Bool
    private let column = UIView()
    private var items: [ReaderItem] = []
    private var pages: [ReaderPage] = []
    /// Each item's place in the column, before zooming.
    private var spans: [Range<CGFloat>] = []
    private var views: [ReaderItem.Key: UIView] = [:]
    private var reported: ReaderItem.Key?
    private var around: Range<Int>?
    /// The page to start at, until there is a layout to scroll in.
    private var landing: ReaderItem.Key?
    private var width: CGFloat = 0
    /// Where the strip was a frame ago.
    private var lastPlace: CGFloat = 0
    private var shown: ViewerChapters?
    private var taps: ReaderTaps?
    private lazy var glide = Glide(self) {}

    init(model: ReaderModel, mode: ReadingMode) {
        self.model = model
        gaps = mode == .continuous
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 3
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        scrollsToTop = false
        addSubview(column)
        let taps = ReaderTaps(self, model: model, zoomed: { [unowned self] in zoomScale > 1.01 },
                              zoom: { [unowned self] in toggleZoom(at: $0) })
        taps.whileMoving = false
        self.taps = taps
    }

    required init?(coder: NSCoder) { nil }

    /// The strip's line at the top of the screen, below the screen's cutout.
    private var top: CGFloat { (contentOffset.y + contentInset.top) / zoomScale }
    private var bottom: CGFloat { (contentOffset.y + bounds.height - contentInset.bottom) / zoomScale }

    // MARK: Showing chapters

    func show(_ chapters: ViewerChapters) {
        shown = chapters
        keepingPlace {
            items = ReaderItem.list(chapters, showsTransition: model.settings.card)
            pages = items.compactMap(\.page)
            measure()
        }
        around = nil
        update()
    }

    func move(to page: ReaderPage) {
        guard let i = items.firstIndex(where: { $0.key == page.key }) else { return }
        glide.stop()
        guard width > 0 else { landing = page.key; return }
        scroll(to: spans[i].lowerBound)
        update()
    }

    func refresh() {
        backgroundColor = model.settings.backdrop
        minimumZoomScale = model.settings.zoomsOut ? 0.5 : 1
        if zoomScale < minimumZoomScale { setZoomScale(1, animated: true) }
        views.values.forEach { $0.setNeedsUpdateProperties() }
        if let shown { show(shown) }
    }

    /// A page's real size came in.
    func resized() {
        keepingPlace { measure() }
        update()
    }

    // MARK: Layout

    /// What stays free on either side of the pages.
    private var side: CGFloat { width * CGFloat(model.settings.padding) / 100 }

    private func measure() {
        guard width > 0 else { return }
        let known = pages.compactMap { model.images.slot($0).size }.map { $0.height / $0.width }
        // What a page is likely to be until it's known.
        let usual = known.isEmpty ? 1.5 : known.sorted()[known.count / 2]
        let gap: CGFloat = gaps ? 15 : 0
        let inner = width - 2 * side
        var line: CGFloat = 0
        spans = items.map { item in
            let height = if let page = item.page { inner * (model.images.slot(page).size.map { $0.height / $0.width } ?? usual) }
                else { max(280, bounds.height * 0.4) }
            defer { line += height + gap }
            return line..<line + height
        }
        let size = CGSize(width: width, height: spans.last?.upperBound ?? 0)
        column.bounds.size = size
        column.center = CGPoint(x: size.width * zoomScale / 2, y: size.height * zoomScale / 2)
        contentSize = CGSize(width: size.width * zoomScale, height: size.height * zoomScale)
    }

    /// Runs `change` and puts what is on screen back where it was. An item cut off by the top edge
    /// keeps its lower end in place, because that is the part being looked at.
    private func keepingPlace(_ change: () -> Void) {
        let line = top
        let marks = zip(items, spans).filter { $1.upperBound > line && $1.lowerBound < bottom }
            .map { ($0.key, $1.lowerBound - line, $1.upperBound - line) }
        change()
        for (key, start, end) in marks {
            guard let i = items.firstIndex(where: { $0.key == key }), spans.indices.contains(i) else { continue }
            return scroll(to: start >= -0.5 ? spans[i].lowerBound - start : spans[i].upperBound - end)
        }
    }

    private func scroll(to line: CGFloat) {
        let least = -contentInset.top
        let most = max(least, contentSize.height + contentInset.bottom - bounds.height)
        let y = min(max(least, line * zoomScale - contentInset.top), most)
        let shift = y - contentOffset.y
        guard abs(line * zoomScale - contentInset.top - contentOffset.y) > 0.01 else { return }
        contentOffset.y = y
        glide.shift(by: shift)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if bounds.width != width { resize() }
        tile()
    }

    /// The first layout, or the screen turned: the same part of the same page stays at the top.
    private func resize() {
        let safe = model.settings.fullscreen ? window?.safeAreaInsets ?? .zero : .zero
        let line = top
        let i = spans.firstIndex { $0.upperBound > line }
        let share = i.map { (line - spans[$0].lowerBound) / max(1, spans[$0].upperBound - spans[$0].lowerBound) } ?? 0
        setZoomScale(1, animated: false)
        glide.stop()
        width = bounds.width
        contentInset = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom, right: 0)
        measure()
        if let landing, let i = items.firstIndex(where: { $0.key == landing }) {
            self.landing = nil
            scroll(to: spans[i].lowerBound)
        } else if let i, spans.indices.contains(i) {
            scroll(to: spans[i].lowerBound + max(0, share) * (spans[i].upperBound - spans[i].lowerBound))
        }
        update()
    }

    private func tile() {
        let reach = bounds.height / zoomScale
        let wanted = spans.indices.filter { spans[$0].upperBound > top - reach / 2 && spans[$0].lowerBound < bottom + reach }
        let keys = Set(wanted.map { items[$0].key })
        for (key, view) in views where !keys.contains(key) {
            view.removeFromSuperview()
            views[key] = nil
        }
        for i in wanted {
            let item = items[i]
            let view = views[item.key] ?? make(item)
            view.frame = CGRect(x: side, y: spans[i].lowerBound, width: width - 2 * side, height: spans[i].upperBound - spans[i].lowerBound)
        }
    }

    private func make(_ item: ReaderItem) -> UIView {
        let view: UIView = if let page = item.page { PageView([model.images.slot(page)], model: model) }
            else { TransitionView(item.transition!, model: model) }
        views[item.key] = view
        column.addSubview(view)
        return view
    }

    // MARK: Where the reader is

    /// The item at the top of the screen, or the chapter's last page as soon as its end is on screen.
    private func current() -> Int? {
        let line = top + 1
        guard let first = spans.firstIndex(where: { $0.upperBound > line }) else { return items.indices.last }
        // At the very end nothing further can reach the top.
        if let end = spans.last?.upperBound, end <= bottom + 1, let last = items.lastIndex(where: { $0.page != nil }) { return max(first, last) }
        guard case .page(let chapter, _, _) = items[first].key else { return first }
        let last = items.lastIndex { if case .page(chapter, _, _) = $0.key { true } else { false } } ?? first
        return spans[last].upperBound <= bottom + 1 ? last : first
    }

    private func update() {
        setNeedsLayout()
        guard width > 0, landing == nil, !items.isEmpty else { return }
        let line = top
        let end = bottom
        let before = zip(items, spans).prefix { $1.upperBound <= line }.count { $0.0.page != nil }
        let visible = zip(items, spans).count { $0.page != nil && $1.upperBound > line && $1.lowerBound < end }
        let range = before..<before + visible
        if range != around {
            around = range
            model.images.focus(pages, visible: range, window: model.state.preload)
        }
        guard let i = current(), items[i].key != reported else { return }
        reported = items[i].key
        model.reached(items[i], byReader: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let moved = abs(contentOffset.y - lastPlace) * traitCollection.displayScale
        lastPlace = contentOffset.y
        if isDragging || isDecelerating, moved > CGFloat(model.settings.hideSpeed.rawValue), model.state.menuVisible {
            model.send(ReaderEventHideMenu.shared)
        }
        update()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { glide.stop() }

    func page(at point: CGPoint) -> ReaderPage? {
        let line = convert(point, to: column).y
        return zip(items, spans).first { $1.contains(line) }?.0.page
    }

    func perform(_ action: TapAction) {
        let step: CGFloat
        switch action {
        case .next, .right: step = 1
        case .prev, .left: step = -1
        default: return model.send(ReaderEventToggleMenu.shared)
        }
        let least = -contentInset.top
        let most = max(least, contentSize.height + contentInset.bottom - bounds.height)
        let target = min(max(least, (glide.target?.y ?? contentOffset.y) + step * bounds.height * 0.75), most)
        guard abs(target - contentOffset.y) > 1 else { return }
        if model.state.menuVisible { model.send(ReaderEventHideMenu.shared) }
        let place = CGPoint(x: contentOffset.x, y: target)
        if model.settings.animates { return glide.move(to: place) }
        glide.stop()
        contentOffset = place
    }

    // MARK: Zoom

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { column }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        // Zoomed out, the strip stays in the middle.
        let free = max(0, (bounds.width - contentSize.width) / 2)
        contentInset.left = free
        contentInset.right = free
    }

    private func toggleZoom(at point: CGPoint) {
        let target = convert(point, to: column)
        let size = CGSize(width: bounds.width / 2, height: bounds.height / 2)
        let change = { [self] in
            if abs(zoomScale - 1) > 0.01 { return setZoomScale(1, animated: false) }
            zoom(to: CGRect(x: target.x - size.width / 2, y: target.y - size.height / 2, width: size.width, height: size.height), animated: false)
        }
        let time = Double(model.settings.zoomTime) / 1000
        if time == 0 || UIAccessibility.isReduceMotionEnabled { return change() }
        UIView.animate(withDuration: time, delay: 0, options: [.curveEaseInOut, .allowUserInteraction], animations: change)
    }
}
