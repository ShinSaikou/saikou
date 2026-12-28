import SaikouRuntime
import SaikouShared
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct ReaderScreen: View {
    let item: Listing
    /// Goes to the title's own screen once the reader is closed; nothing where it was opened from there.
    let showTitle: () -> Void
    @State private var model: ReaderModel
    @Environment(Library.self) private var library
    @Environment(RuntimeModel.self) private var runtime
    @Environment(Downloads.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.palette) private var colors
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("downloadedOnly") private var offline = false
    @State private var tab = 0
    /// A chapter that takes long to open gets its bar, to go back by.
    @State private var waited = false
    @State private var zonesShown = false
    /// The chapter's page on the web.
    @State private var link: URL?
    @State private var browsing = false
    private var stored = StoredReaderSettings()

    init(item: Listing, chapter: SaikouRuntime.Chapter, showTitle: @escaping () -> Void = {}) {
        self.item = item
        self.showTitle = showTitle
        _model = State(initialValue: ReaderModel(item: item, chapter: chapter))
    }

    private var settings: ReaderSettings {
        let title = library.listings[item.id] ?? item
        return stored.settings(item.id, mode: title.readingMode ?? stored.mode, rotation: title.rotation ?? stored.rotation, night: scheme == .dark)
    }
    /// The chapter buttons and the page slider stand at the side of the screen.
    private var side: Bool { stored.side[settings.mode] }
    private var bars: Bool { model.state.menuVisible || model.failure != nil || (!model.ready && waited) }

    var body: some View {
        let settings = settings
        let ink: Color = settings.light ? .black : .white
        ZStack {
            Color(uiColor: settings.backdrop).ignoresSafeArea()
            if let failure = model.failure {
                RetryView(reason: failure) { open() }.foregroundStyle(ink)
            } else {
                Group {
                    ReaderCanvas(viewer: model.viewer) { if zonesShown { zonesShown = false } }
                        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { model.landscape = $0 }
                    if zonesShown { TapMap(settings: settings).transition(.opacity) }
                }.ignoresSafeArea(edges: settings.fullscreen ? .all : [])
                if !model.ready { ProgressView().controlSize(.large).tint(ink) }
            }
            if model.ready, !model.state.menuVisible, stored.number {
                PageNumber(page: model.page + 1, last: model.lastPage + 1, count: model.pageCount).frame(maxHeight: .infinity, alignment: .bottom)
            }
            PageFilter(stored: stored)
            VStack(spacing: 0) {
                if bars { header.transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)) }
                ZStack {
                    if model.ready, bars, side {
                        sideBar.transition(reduceMotion ? .opacity : .move(edge: stored.sideLeft ? .leading : .trailing).combined(with: .opacity))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.ready, bars { footer.transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)) }
            }
            .foregroundStyle(colors.ink)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: bars)
            if model.state.dialog is ReaderDialogLoading { loading }
            if let toast = model.toast { ToastText(text: toast, bottom: side ? 74 : 130) }
        }
        .background { keys }
        .animation(.easeInOut(duration: 0.3), value: zonesShown)
        .animation(.easeOut(duration: 0.15), value: model.toast)
        .notice($model.notice)
        .interactiveDismissDisabled()
        .sheet(item: panel) { panel in
            switch panel {
            case .settings: ReaderSheet(item: item, model: model, tab: $tab)
            case .mode: ModeSheet(item: item)
            case .rotation: RotationSheet(item: item) { model.tell($0) }
            case .page(let page): PageActions(item: item, page: page, model: model)
            case .note(let chapter, let index): PageNoteEditor(item: item, chapter: model.chapter(chapter), index: index)
            }
        }
        .sheet(isPresented: $browsing) { if let link { SourceBrowser(url: link) {} } }
        .onChange(of: settings, initial: true) { old, value in
            model.settings = value
            if old.zones != value.zones || old.invert != value.invert, old.mode.isStrip == value.mode.isStrip { zonesShown = true }
        }
        .onChange(of: colors.accent, initial: true) { _, value in model.accent = value }
        .onChange(of: stored.awake, initial: true) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
        .onChange(of: phase) { _, value in
            model.send(value == .active ? ReaderEventResumed.shared : ReaderEventPaused.shared)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.send(ReaderEventTrimMemory(level: ReaderStateMachine.companion.TRIM_MEMORY_RUNNING_LOW))
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.finish()
        }
        .statusBarHidden(settings.fullscreen && !bars)
        .persistentSystemOverlays(bars || !settings.fullscreen ? .automatic : .hidden)
        .task(id: runtime.host != nil) {
            model.library = library
            model.downloads = downloads
            Notices.shared.seen(item.id)
            open()
        }
        .task {
            zonesShown = stored.showsZones || !stored.sawZones
            stored.sawZones = true
            try? await Task.sleep(for: .milliseconds(700))
            waited = true
        }
        .task(id: "\(model.chapter.url) \(runtime.host != nil)") {
            link = nil
            guard case .online(let source, _) = item.book.origin, let host = runtime.host else { return }
            let address = try? await host.chapterURL(ChapterParams(sourceId: source.id, chapter: model.chapter))
            if !Task.isCancelled { link = address.flatMap(URL.init(website:)) }
        }
        .alert("Couldn’t save changes", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
            Button("OK") { library.error = nil }
        } message: { Text(library.error ?? "") }
    }

    private func open() {
        model.open(item.session(from: model.chapter, skips: ChapterSkips(.standard), offline: offline, library: library, downloads: downloads),
                   host: runtime.host)
    }

    // MARK: Bars

    private var chrome: Color { colors.bar.mix(with: colors.container, by: 0.27).opacity(0.96) }

    private var header: some View {
        let chapter = model.chapter
        let marked = library.bookmarked(library.listing(item.book), chapter)
        return HStack(spacing: 0) {
            Button("Close", image: .arrowBack) { dismiss() }
            Button {
                dismiss()
                showTitle()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.book.title).font(.body.weight(.medium))
                    if !item.book.isLocal { Text(chapter.name).font(.subheadline) }
                }.lineLimit(1).padding(.leading, 6).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(Rectangle())
            }.accessibilityHint("Opens the title")
            Button(marked ? "Remove bookmark" : "Bookmark", image: marked ? .bookmarkFilled : .bookmarkBorder) {
                library.bookmark(item, chapter)
            }
            if let link {
                BarMenu("Reader menu") {
                    Button("Open in WebView") { browsing = true }
                    Button("Open in browser") { openURL(link) }
                    ShareLink("Share", item: link)
                }
            }
        }
        .buttonStyle(.plain).labelStyle(BarIconStyle()).padding(.horizontal, 4)
        .frame(minHeight: 62).background(chrome.ignoresSafeArea(edges: [.top, .horizontal]))
    }

    private var footer: some View {
        let mode = settings.mode
        // Right to left, the next chapter is on the left.
        let reverse = mode == .rightToLeft
        return VStack(spacing: 8) {
            if !side {
                HStack(spacing: 5) {
                    chapterButton(left: true, forward: reverse)
                    if model.pageCount > 1 {
                        scrubber(reverse: reverse).padding(.horizontal, 16).frame(height: 48).background(chrome, in: Capsule())
                    } else { Spacer() }
                    chapterButton(left: false, forward: !reverse)
                }.padding(.horizontal, 8)
            }
            HStack(spacing: 0) {
                if model.note(library) != nil {
                    action("This page has a note", Image(.editNote)) { model.send(ReaderEventEditCurrentNote.shared) }
                }
                action("Reading mode", Image(mode.icon)) { show(ReaderDialogReadingModeSelect.shared) }
                action("Rotation", Image(settings.rotation.icon)) { show(ReaderDialogOrientationSelect.shared) }
                action("Crop borders", Image(settings.crop ? "CropOn" : "CropOff")) {
                    if mode.isStrip { stored.stripCrop.toggle() } else { stored.crop.toggle() }
                    model.tell(settings.crop ? "On" : "Off")
                }.accessibilityValue(settings.crop ? "On" : "Off")
                if model.two { action("Shift pages", Image(.swapHoriz)) { stored.shift(item.id) } }
                action("Reader settings", Image(.settings)) { show(ReaderDialogSettings.shared) }
            }.padding(.horizontal, 8).frame(height: 54).background(chrome.ignoresSafeArea(edges: [.bottom, .horizontal]))
        }.buttonStyle(.plain)
    }

    /// The previous chapter is on top, whichever way the pages are read.
    private var sideBar: some View {
        GeometryReader { area in
            VStack(spacing: 5) {
                chapterButton(left: true, forward: false, upright: true)
                if model.pageCount > 1 {
                    scrubber(vertical: true).padding(.vertical, 16).frame(width: 48).background(chrome, in: Capsule())
                } else { Spacer() }
                chapterButton(left: false, forward: true, upright: true)
            }
            .buttonStyle(.plain).padding(.vertical, UIDevice.current.userInterfaceIdiom == .pad ? 24 : 8)
            // On a phone held sideways the share alone would leave no track to drag on.
            .frame(height: max(area.size.height * CGFloat(stored.sideHeight) / 100, min(area.size.height, 300)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: stored.sideLeft ? .bottomLeading : .bottomTrailing)
        }.padding(.horizontal, 8)
    }

    private func scrubber(reverse: Bool = false, vertical: Bool = false) -> some View {
        PageScrubber(count: model.pageCount, position: model.page, reverse: reverse, vertical: vertical,
                     drag: { model.send(ReaderEventSliderMoved(index: Int32($0))) },
                     release: { model.send(ReaderEventSliderReleased(index: Int32($0))) })
    }

    private func action(_ name: String, _ icon: Image, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            icon.frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }.accessibilityLabel(name)
    }

    private func chapterButton(left: Bool, forward: Bool, upright: Bool = false) -> some View {
        let enabled = forward ? model.hasNext : model.hasPrevious
        return Button {
            model.send(forward ? ReaderEventNextChapter.shared : ReaderEventPreviousChapter.shared)
        } label: {
            Image(left ? .skipPrevious : .skipNext).rotationEffect(.degrees(upright ? 90 : 0)).opacity(enabled ? 1 : 0.34)
                .frame(width: 44, height: 44).background(chrome, in: Circle())
        }
        .disabled(!enabled).accessibilityLabel(forward ? "Next chapter" : "Previous chapter")
    }

    /// While a chapter asked for by its button loads.
    private var loading: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            HStack(spacing: 24) {
                ProgressView().tint(colors.accent)
                Text("Loading…").font(.subheadline)
            }.padding(24).foregroundStyle(colors.ink).background(colors.bar, in: .rect(cornerRadius: 28))
        }
    }

    // MARK: Dialogs

    private enum Panel: Identifiable {
        case settings, mode, rotation
        case page(ReaderPage)
        case note(Int64, Int)

        init?(_ dialog: (any ReaderDialog)?) {
            switch dialog {
            case is ReaderDialogSettings: self = .settings
            case is ReaderDialogReadingModeSelect: self = .mode
            case is ReaderDialogOrientationSelect: self = .rotation
            case let dialog as ReaderDialogPageActions: self = .page(dialog.page)
            case let dialog as ReaderDialogPageNote: self = .note(dialog.chapterId, Int(dialog.pageIndex))
            default: return nil
            }
        }

        var id: String {
            switch self {
            case .settings: "settings"
            case .mode: "mode"
            case .rotation: "rotation"
            case .page(let page): "page \(page.key)"
            case .note(let chapter, let index): "note \(chapter) \(index)"
            }
        }
    }

    private var panel: Binding<Panel?> {
        Binding(get: { Panel(model.state.dialog) }, set: { if $0 == nil { model.send(ReaderEventDismissDialog.shared) } })
    }

    private func show(_ dialog: any ReaderDialog) { model.send(ReaderEventShowDialog(dialog: dialog)) }

    // MARK: Keyboard

    /// The keys of an attached keyboard, as buttons nobody sees.
    private var keys: some View {
        Group {
            key(.leftArrow) { model.viewer?.perform(.left) }
            key(.rightArrow) { model.viewer?.perform(.right) }
            key(.upArrow) { model.viewer?.perform(.prev) }
            key(.downArrow) { model.viewer?.perform(.next) }
            key(.pageUp) { model.viewer?.perform(.prev) }
            key(.pageDown) { model.viewer?.perform(.next) }
            key("n") { model.send(ReaderEventNextChapter.shared) }
            key("p") { model.send(ReaderEventPreviousChapter.shared) }
            key(.escape) { dismiss() }
        }.opacity(0).accessibilityHidden(true).allowsHitTesting(false).disabled(model.state.dialog != nil || browsing)
    }

    private func key(_ key: KeyEquivalent, _ act: @escaping () -> Void) -> some View {
        Button("", action: act).keyboardShortcut(key, modifiers: [])
    }
}

/// Holds the viewer the model built, which changes with the reading mode.
private struct ReaderCanvas: UIViewRepresentable {
    let viewer: (any PageViewer)?
    /// Called as soon as a finger is down, whatever the touch turns out to be.
    let touched: () -> Void

    final class Watch: UIGestureRecognizer {
        var touched: () -> Void = {}
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            touched()
            state = .failed
        }
    }

    func makeCoordinator() -> Watch { Watch() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.addGestureRecognizer(context.coordinator)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.touched = touched
        guard view.subviews.first !== viewer else { return }
        view.subviews.forEach { $0.removeFromSuperview() }
        guard let viewer else { return }
        viewer.frame = view.bounds
        viewer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(viewer)
    }
}

/// The page number, dark around the edges so it can be read on any page.
private struct PageNumber: View {
    let page: Int
    /// The later one while two pages show.
    let last: Int
    let count: Int

    var body: some View {
        let two = last > page
        let text = Text(two ? "\(page)-\(last) / \(count)" : "\(page) / \(count)").font(.caption.bold().monospacedDigit()).kerning(1)
        ZStack {
            ForEach(0..<8) { i in
                let angle = Double(i) * .pi / 4
                text.foregroundStyle(Color(white: 45 / 255)).offset(x: cos(angle), y: sin(angle))
            }
            text.foregroundStyle(Color(white: 235 / 255))
        }.allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel(two ? "Pages \(page) and \(last) of \(count)" : "Page \(page) of \(count)")
    }
}

/// A word at the bottom, gone after a moment.
private struct ToastText: View {
    let text: String
    /// What the bars at the bottom take.
    let bottom: CGFloat

    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 12)
            .background(Color(white: 0.2).opacity(0.95), in: Capsule())
            .padding(.bottom, bottom).frame(maxHeight: .infinity, alignment: .bottom)
            .transition(.opacity).allowsHitTesting(false)
    }
}

/// Where the taps go, drawn over the page.
private struct TapMap: View {
    let settings: ReaderSettings

    var body: some View {
        GeometryReader { area in
            let layout = TapLayout.companion.of(value: Int32(settings.zones), mode: settings.mode.shared)
            ForEach(Array(layout.zones.enumerated()), id: \.offset) { _, zone in
                let zone = zone.inverted(mode: settings.invert.shared)
                let (name, color) = look(zone.action)
                let (width, height) = (CGFloat(zone.right - zone.left), CGFloat(zone.bottom - zone.top))
                color.opacity(0.8).overlay { Text(name).font(.title3).foregroundStyle(.white).shadow(color: .black, radius: 1) }
                    .frame(width: width * area.size.width, height: height * area.size.height)
                    .offset(x: CGFloat(zone.left) * area.size.width, y: CGFloat(zone.top) * area.size.height)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private func look(_ action: TapAction) -> (String, Color) {
        switch action {
        case .prev: ("Prev", Color(red: 1, green: 0x77 / 255, blue: 0x33 / 255))
        case .next: ("Next", Color(red: 0x84 / 255, green: 0xE2 / 255, blue: 0x96 / 255))
        case .left: ("Left", Color(red: 0x7D / 255, green: 0x11 / 255, blue: 0x28 / 255))
        case .right: ("Right", Color(red: 0xA6 / 255, green: 0xCF / 255, blue: 0xD5 / 255))
        default: ("Menu", .gray)
        }
    }
}

/// The custom filter's brightness and color, over the page and under the bars.
private struct PageFilter: View {
    let stored: StoredReaderSettings
    @Environment(\.scenePhase) private var phase
    /// The device's brightness before the reader changed it.
    @State private var before: CGFloat?

    /// What the screen is set to; nil leaves it alone.
    private var bright: Int? { stored.dims && stored.brightness > 0 && phase == .active ? stored.brightness : nil }

    var body: some View {
        ZStack {
            if stored.dims, stored.brightness < 0 { Color.black.opacity(Double(-stored.brightness) / 100) }
            if stored.filters { FilterColor(stored.filter).color.blendMode(stored.filterMode.blend) }
        }
        .ignoresSafeArea().allowsHitTesting(false)
        .onChange(of: bright, initial: true) { _, value in set(value) }
        .onDisappear { set(nil) }
    }

    private func set(_ value: Int?) {
        guard let screen = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.screen }).first else { return }
        if let value {
            if before == nil { before = screen.brightness }
            screen.brightness = CGFloat(value) / 100
        } else if let old = before {
            screen.brightness = old
            before = nil
        }
    }
}

private struct PageScrubber: View {
    let count: Int
    let position: Int
    let reverse: Bool
    /// The first page is on top.
    let vertical: Bool
    let drag: (Int) -> Void
    let release: (Int) -> Void
    @Environment(\.palette) private var colors

    private func page(at point: CGPoint, length: CGFloat) -> Int {
        let fraction = min(1, max(0, (vertical ? point.y : point.x) / length))
        return Int(((reverse ? 1 - fraction : fraction) * CGFloat(count - 1)).rounded())
    }

    var body: some View {
        // Both numbers stay as wide as the larger one, so the track doesn't move.
        let current = Text(String(count)).hidden()
            .overlay(alignment: vertical ? .center : reverse ? .leading : .trailing) { Text(String(position + 1)).fixedSize() }
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if reverse { Text(String(count)) } else { current }
            track
            if reverse { current } else { Text(String(count)) }
        }
        .font(.body.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page")
        .accessibilityValue("\(position + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            release(min(count - 1, max(0, position + (direction == .increment ? 1 : -1))))
        }
    }

    private var track: some View {
        GeometryReader { geo in
            let length = max(vertical ? geo.size.height : geo.size.width, 1)
            let place = length * CGFloat(position) / CGFloat(max(count - 1, 1))
            ZStack(alignment: vertical ? .top : .leading) {
                along(Capsule().fill(colors.container), length, 16)
                along(Capsule().fill(colors.accent), place, 16)
                if count > 1 && count < 55 {
                    ForEach(0..<count, id: \.self) { i in
                        let dot = (length - 10) * CGFloat(i) / CGFloat(count - 1) + 3
                        Circle().fill(i < position ? colors.onAccent : colors.accent).frame(width: 3, height: 3)
                            .offset(x: vertical ? 0 : dot, y: vertical ? dot : 0)
                    }
                }
                along(Capsule().fill(colors.accent), 4, 38)
                    .overlay { Capsule().stroke(colors.bar, lineWidth: 2) }
                    .offset(x: vertical ? 0 : place - 2, y: vertical ? place - 2 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: vertical ? .top : .leading)
            .scaleEffect(x: reverse ? -1 : 1)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag(page(at: $0.location, length: length)) }
                .onEnded { release(page(at: $0.location, length: length)) })
        }
    }

    private func along(_ part: some View, _ length: CGFloat, _ thickness: CGFloat) -> some View {
        part.frame(width: vertical ? thickness : length, height: vertical ? length : thickness)
    }
}
