import SaikouShared
import SwiftUI

/// Draws a decoded page over its whole bounds.
final class PictureView: UIView {
    var image: PageImage? {
        didSet {
            guard image !== oldValue else { return }
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            for slice in image?.slices ?? [] {
                let part = CALayer()
                part.contents = slice.image
                layer.addSublayer(part)
            }
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = traitCollection.displayScale
        for (part, slice) in zip(layer.sublayers ?? [], image.slices) {
            // On whole pixels, so no line shows between two slices.
            let top = (slice.top * bounds.height * scale).rounded() / scale
            let bottom = (slice.bottom * bounds.height * scale).rounded() / scale
            part.frame = CGRect(x: 0, y: top, width: bounds.width, height: bottom - top)
        }
        CATransaction.commit()
    }
}

/// The reason a page isn't there, with a spinner or a button under it, in the middle of the view.
private final class CardView: UIView {
    private let stack = UIStackView()
    private let text = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let button = UIButton(configuration: .bordered())
    private var action: () -> Void = {}

    init() {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        text.numberOfLines = 0
        text.textAlignment = .center
        text.font = .preferredFont(forTextStyle: .callout)
        text.adjustsFontForContentSizeCategory = true
        button.configuration?.title = "Retry"
        button.addAction(UIAction { [weak self] _ in self?.action() }, for: .primaryActionTriggered)
        for part in [text, spinner, button] { stack.addArrangedSubview(part) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func set(_ failure: String?, light: Bool, retry: @escaping () -> Void) {
        text.text = failure
        text.isHidden = failure == nil
        action = retry
        tintColor = light ? .black : .white
        text.textColor = tintColor
        spinner.color = tintColor
        if failure == nil { spinner.startAnimating() } else { spinner.stopAnimating() }
        button.isHidden = failure == nil
    }
}

/// One page in a viewer: the picture once it's there, the reason and a retry button when it failed.
class PageView: UIView {
    let slot: PageSlot
    let picture = PictureView()
    private let card = CardView()
    fileprivate unowned let model: ReaderModel

    init(_ slot: PageSlot, model: ReaderModel) {
        self.slot = slot
        self.model = model
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(picture)
        addSubview(card)
        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    required init?(coder: NSCoder) { nil }

    override func updateProperties() {
        super.updateProperties()
        let number = Int(slot.page.number)
        picture.image = slot.image
        card.isHidden = slot.image != nil
        isAccessibilityElement = slot.failure == nil
        accessibilityLabel = "Page \(number)"
        if slot.image == nil {
            card.set(slot.failure, light: model.settings.light) { [weak self] in
                guard let self else { return }
                model.images.retry(slot)
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = bounds
        picture.frame = bounds
    }
}

/// A page of the paged viewer: fitted to the screen, zoomed by pinch or double tap.
final class ZoomPageView: PageView, UIScrollViewDelegate {
    private let scroll = UIScrollView()
    private let shade = CAGradientLayer()
    private var fitted: (area: CGRect, size: CGSize, scale: PageScale, start: ZoomStart)?
    private var opening: Task<Void, Never>?
    /// What the screen's cutouts take.
    var insets = UIEdgeInsets.zero { didSet { if insets != oldValue { setNeedsLayout() } } }
    /// Set while the reader is on this page: whether it came here reading on, not back.
    var entered: Bool? {
        didSet {
            guard entered != oldValue else { return }
            openWide()
        }
    }

    override init(_ slot: PageSlot, model: ReaderModel) {
        super.init(slot, model: model)
        scroll.delegate = self
        scroll.maximumZoomScale = 5
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.panGestureRecognizer.isEnabled = false
        scroll.addSubview(picture)
        insertSubview(scroll, at: 0)
        layer.insertSublayer(shade, at: 0)
    }

    required init?(coder: NSCoder) { nil }

    var isZoomed: Bool { scroll.zoomScale > 1.01 }

    override func updateProperties() {
        super.updateProperties()
        if let margins = slot.margins, slot.image != nil {
            shade.isHidden = false
            shade.colors = [margins.top, margins.bottom].map { ($0 ? UIColor.black : .white).cgColor }
        } else { shade.isHidden = true }
    }

    override func layoutSubviews() {
        let place = picture.frame
        super.layoutSubviews()
        picture.frame = place
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
        let area = bounds.inset(by: insets)
        guard let size = slot.size, area.width > 0, area.height > 0 else { return }
        let settings = model.settings
        let start = settings.start.side(settings.mode)
        if let fitted, fitted == (area, size, settings.scale, start) { return }
        fitted = (area, size, settings.scale, start)
        opening?.cancel()
        scroll.setZoomScale(1, animated: false)
        scroll.frame = area
        let (wide, high) = (area.width / size.width, area.height / size.height)
        let scale = switch settings.scale {
        // A strip opened in the paged viewer would be a sliver: it fills the width and scrolls.
        case .screen: size.height * wide > area.height * 3 ? wide : min(wide, high)
        case .stretch: max(wide, high)
        case .width: wide
        case .height: high
        case .original: 1 / traitCollection.displayScale
        case .smart: size.height > size.width ? wide : high
        }
        picture.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        scroll.contentSize = picture.frame.size
        center()
        scroll.contentOffset = CGPoint(x: edge(start), y: -scroll.contentInset.top)
        openWide()
    }

    /// The offset that shows that side of the page.
    private func edge(_ side: ZoomStart) -> CGFloat {
        let most = max(0, scroll.contentSize.width - scroll.bounds.width)
        guard most > 0 else { return -scroll.contentInset.left }
        return switch side {
        case .right: most
        case .center: most / 2
        default: 0
        }
    }

    private func center() {
        let content = scroll.contentSize
        let x = max(0, (scroll.bounds.width - content.width) / 2)
        let y = max(0, (scroll.bounds.height - content.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        // While the page fits, every drag belongs to the viewer around it.
        scroll.panGestureRecognizer.isEnabled = content.width > scroll.bounds.width + 1 || content.height > scroll.bounds.height + 1
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { slot.image == nil ? nil : picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { opening?.cancel() }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { opening?.cancel() }

    /// A page wider than high is zoomed until it fills the height, starting at the side it is read from.
    private func openWide() {
        opening?.cancel()
        let settings = model.settings
        guard let entered, let fitted, settings.zoomsWide, settings.scale == .screen, !isZoomed,
              fitted.size.width > fitted.size.height, picture.frame.height > 0 else { return }
        let target = scroll.bounds.height / picture.frame.height
        guard target > 1.01 else { return }
        var side = settings.start.side(settings.mode)
        if !entered { side = side == .left ? .right : side == .right ? .left : side }
        opening = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, self.entered != nil, slot.image != nil, !isZoomed else { return }
            scroll.maximumZoomScale = max(5, target)
            animate(0.5) {
                self.scroll.zoomScale = target
                self.scroll.contentOffset = CGPoint(x: self.edge(side), y: 0)
            }
        }
    }

    private func animate(_ seconds: Double, _ change: @escaping () -> Void) {
        guard seconds > 0, !UIAccessibility.isReduceMotionEnabled else { return change() }
        UIView.animate(withDuration: seconds, delay: 0, options: [.curveEaseInOut, .allowUserInteraction], animations: change)
    }

    /// Moves a page that is wider than the screen by a screen's width. False when it ends there.
    func pan(right: Bool) -> Bool {
        let most = scroll.contentSize.width - scroll.bounds.width
        let x = scroll.contentOffset.x
        guard most > 1, right ? x < most - 1 : x > 1 else { return false }
        opening?.cancel()
        let to = min(max(0, x + (right ? 1 : -1) * scroll.bounds.width), most)
        animate(0.25) { self.scroll.contentOffset.x = to }
        return true
    }

    func toggleZoom(at point: CGPoint) {
        opening?.cancel()
        if isZoomed { return resetZoom(animated: true) }
        guard slot.image != nil else { return }
        let target = convert(point, to: picture)
        let size = CGSize(width: scroll.bounds.width / 2, height: scroll.bounds.height / 2)
        animate(Double(model.settings.zoomTime) / 1000) {
            self.scroll.zoom(to: CGRect(x: target.x - size.width / 2, y: target.y - size.height / 2, width: size.width, height: size.height),
                             animated: false)
        }
    }

    func resetZoom(animated: Bool) {
        opening?.cancel()
        guard isZoomed else { return }
        animate(animated ? Double(model.settings.zoomTime) / 1000 : 0) { self.scroll.zoomScale = 1 }
    }
}

/// The card between two chapters: which one ended, which one follows, and how its loading goes.
final class TransitionView: UIView {
    init(_ transition: ChapterTransition, model: ReaderModel) {
        super.init(frame: .zero)
        let content = UIHostingConfiguration { TransitionCard(transition: transition, model: model) }.margins(.all, 0).makeContentView()
        content.backgroundColor = .clear
        content.frame = bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(content)
    }

    required init?(coder: NSCoder) { nil }
}

private struct TransitionCard: View {
    let transition: ChapterTransition
    let model: ReaderModel

    var body: some View {
        let forward = transition is ChapterTransition.Next
        let gap = transition.to.map {
            MissingChaptersKt.calculateChapterGap(higherReaderChapter: forward ? $0 : transition.from,
                                                  lowerReaderChapter: forward ? transition.from : $0)
        } ?? 0
        VStack(alignment: .leading, spacing: 24) {
            if forward {
                name("Finished:", transition.from)
                missing(gap)
                if let to = transition.to { name("Next:", to) } else { box("There’s no next chapter", .info) }
            } else {
                if let to = transition.to { name("Previous:", to) } else { box("There’s no previous chapter", .info) }
                missing(gap)
                name("Current:", transition.from)
            }
            if let to = transition.to { progress(to) }
        }
        .frame(maxWidth: 460, alignment: .leading).padding(.horizontal, 32).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(model.settings.light ? .black : .white)
    }

    private func name(_ label: String, _ chapter: ReaderChapter) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.medium))
            (model.isDownloaded(chapter) ? Text("\(Image(systemName: "checkmark.circle.fill")) \(chapter.chapter.name)") : Text(chapter.chapter.name))
                .font(.title3).lineLimit(5)
            if let group = chapter.chapter.scanlator, !group.isEmpty {
                Text(group).font(.caption).opacity(0.78).lineLimit(2)
            }
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private func missing(_ count: Int32) -> some View {
        if count > 0 {
            box(count == 1 ? "Skipping 1 chapter, either the source is missing it or it has been filtered out"
                : "Skipping \(count) chapters, either the source is missing them or they have been filtered out", .warning)
        }
    }

    private func box(_ text: String, _ symbol: ImageResource) -> some View {
        HStack(spacing: 16) {
            Image(symbol).foregroundStyle(symbol == .info ? model.accent : .red)
            Text(text).font(.subheadline)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.4), lineWidth: 1) }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func progress(_ to: ReaderChapter) -> some View {
        switch model.status[to.chapter.id] {
        case .loading:
            VStack(spacing: 8) {
                ProgressView().tint(model.settings.light ? .black : .white)
                Text("Loading pages…").font(.subheadline)
            }.frame(maxWidth: .infinity)
        case .failed(let reason):
            VStack(spacing: 12) {
                Text("Failed to load pages: \(reason)").font(.subheadline).multilineTextAlignment(.center)
                Button("Retry") { model.send(ReaderEventPreloadRequested(chapter: to)) }.buttonStyle(.bordered).tint(model.accent)
            }.frame(maxWidth: .infinity)
        case nil: EmptyView()
        }
    }
}
