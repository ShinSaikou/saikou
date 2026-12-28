import Observation
import SaikouRuntime
import SaikouShared
import SwiftUI

/// Runs the reader for one title. What happens to the reader goes as an event through
/// `ReaderStateMachine`, the same one Android's reader runs on, and this class carries out what it
/// answers with: loading chapters, moving the viewer, saving progress.
@MainActor @Observable final class ReaderModel {
    enum Status: Equatable {
        case loading
        case failed(String)
    }

    private(set) var state = ReaderSupportKt.initialReaderState()
    private(set) var viewer: (any PageViewer)?
    /// The chapters being loaded, and those that failed.
    private(set) var status: [Int64: Status] = [:]
    /// Why the reader couldn't open.
    private(set) var failure: String?
    /// What went wrong, for the bar at the bottom.
    var notice: String?
    /// A word on what was just changed.
    private(set) var toast: String?
    var settings = ReaderSettings() { didSet { apply(oldValue) } }
    /// Whether the pages have more width than height. The screen says so.
    var landscape = false {
        didSet {
            guard landscape != oldValue, settings.two else { return }
            applyLook()
            viewer?.refresh()
        }
    }
    /// Two pages show side by side.
    var two: Bool {
        SpreadsKt.twoPagesShown(enabled: settings.two, layout: settings.twoPages.shared, mode: settings.mode.shared, landscape: landscape)
    }

    @ObservationIgnored let images = PageStore()
    @ObservationIgnored var library: Library?
    @ObservationIgnored var downloads: Downloads?
    @ObservationIgnored var accent = Color.accentColor
    @ObservationIgnored private var host: ExtensionHost?
    @ObservationIgnored private let item: Listing
    /// In reading order. A chapter's id in the session is its place in this list.
    @ObservationIgnored private var chapters: [SaikouRuntime.Chapter]
    @ObservationIgnored private var first: Int64 = 0
    @ObservationIgnored private var machine: ReaderStateMachine?
    @ObservationIgnored private var events: [any ReaderEvent] = []
    @ObservationIgnored private var working = false
    @ObservationIgnored private var telling: Task<Void, Never>?
    @ObservationIgnored private var contents: [Int64: ChapterContent] = [:]
    @ObservationIgnored private var loads: [Int64: Task<Void, Never>] = [:]
    /// The chapter to show as soon as it's loaded; the others only become neighbours.
    @ObservationIgnored private var opening: Int64?
    @ObservationIgnored private var reading: (chapter: Int64, since: Date)?

    init(item: Listing, chapter: SaikouRuntime.Chapter) {
        self.item = item
        chapters = [chapter]
    }

    var ready: Bool { state.phase is ReaderPhaseReady }
    var page: Int { Int(state.currentPage) }
    var pageCount: Int { Int(state.totalPages) }
    /// The later page while two show.
    var lastPage: Int { state.spreadLastPage?.intValue ?? page }
    /// The chapter on screen; the one being opened before that.
    var chapter: SaikouRuntime.Chapter { chapters[Int(state.currentChapter?.chapter.id ?? first)] }
    var hasPrevious: Bool { state.window?.prevChapter != nil }
    var hasNext: Bool { state.window?.nextChapter != nil }

    // MARK: Session

    /// Opens the reader on one of `chapters`, or tries again after a failure. A chapter that isn't
    /// downloaded needs `host`.
    func open(_ chapters: [SaikouRuntime.Chapter], host: ExtensionHost?) {
        self.host = host
        guard !ready, loads.isEmpty else { return }
        let opened = chapter.url
        contents = [:]
        self.chapters = chapters
        first = Int64(chapters.firstIndex { $0.url == opened } ?? 0)
        failure = nil
        status = [:]
        state = ReaderSupportKt.initialReaderState()
        let memory = ProcessInfo.processInfo.physicalMemory
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.nativeBounds.size }.first ?? .zero
        let window = ReaderSupportKt.preloadWindow(heapBytes: Int64(memory / 4), lowRam: memory < 4 << 30,
                                                   widthPx: Int32(screen.width), heightPx: Int32(screen.height))
        machine = ReaderStateMachine(longTapEnabled: { [unowned self] in .init(bool: settings.holds) }, preloadWindow: { window },
                                     showReadingMode: { [unowned self] in .init(bool: settings.tellsMode) })
        images.content = { [unowned self] id in
            contents[id].map { ($0, Artwork.key(item.book, chapters[Int(id)])) }
        }
        images.resized = { [unowned self] in viewer?.resized() }
        let session = ReaderSupportKt.readerSession(title: item.book.title, chapters: chapters.enumerated().map { id, chapter in
            ReaderSupportKt.readerChapter(id: Int64(id), url: chapter.url, name: chapter.name,
                                          number: chapter.chapterNumber, scanlator: chapter.scanlator)
        })
        send(ReaderEventSessionLoaded(manga: session.manga, session: session, initialChapterId: first, incognito: library?.incognito == true,
                                      effectiveMode: settings.mode.shared, effectiveOrientation: settings.rotation.shared))
    }

    func finish() {
        send(ReaderEventFinishing.shared)
        for task in loads.values { task.cancel() }
        images.stop()
        ScreenRotation.hold(.free)
        Task { await Artwork.shared.trimPages() }
    }

    private func applyLook() {
        images.look = PageLook(wide: two ? .whole : settings.wide, crop: settings.crop, gray: settings.gray, inverted: settings.inverted,
                               margins: settings.background == .automatic && !settings.mode.isStrip)
    }

    private func apply(_ old: ReaderSettings) {
        guard settings != old else { return }
        applyLook()
        if settings.mode != old.mode || settings.rotation != old.rotation {
            send(ReaderEventPreferencesChanged(effectiveMode: settings.mode.shared, effectiveOrientation: settings.rotation.shared))
        }
        viewer?.refresh()
    }

    // MARK: Events

    func send(_ event: any ReaderEvent) {
        events.append(event)
        // An event sent while another one is worked off waits for its turn.
        guard !working, let machine else { return }
        working = true
        defer { working = false }
        while !events.isEmpty {
            let step = machine.reduce(state: state, event: events.removeFirst())
            state = step.first!
            for effect in step.second as! [any ReaderEffect] { perform(effect) }
        }
    }

    /// The viewer is on `item`. `byReader` when a tap or swipe took it there.
    func reached(_ item: ReaderItem, byReader: Bool) {
        if byReader, state.menuVisible, !state.scrubbing, !state.movingBySlider { send(ReaderEventHideMenu.shared) }
        if let page = item.page {
            send(ReaderEventPageSelected(page: page, alsoShown: item.pages.dropFirst().first))
        } else if let transition = item.transition {
            if transition.to != nil {
                send(ReaderEventTransitionSelected(transition: transition))
            } else if transition is ChapterTransition.Next {
                // Nothing follows, so the reader is probably done.
                send(ReaderEventShowMenu.shared)
            }
        }
    }

    /// A page was held.
    func hold(_ page: ReaderPage) {
        guard settings.holds || state.menuVisible else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        send(ReaderEventPageLongTapped(page: page))
    }

    func chapter(_ id: Int64) -> SaikouRuntime.Chapter { chapters[Int(id)] }

    /// The chapter's note for the page on screen.
    func note(_ library: Library) -> String? {
        library.listing(item.book).android?.chapters[chapter.url]?.notes?[page]?.text
    }

    func isDownloaded(_ chapter: ReaderChapter) -> Bool {
        guard !item.book.isLocal, let downloads else { return false }
        return downloads.keys.contains(Artwork.key(item.book, chapters[Int(chapter.chapter.id)]))
    }

    /// The page as a file of its own, to share or save.
    func file(_ page: ReaderPage) async throws -> URL {
        let id = page.chapter.chapter.id
        guard let content = contents[id] else { throw ComicError.unavailable }
        let chapter = chapters[Int(id)]
        return try await Artwork.shared.pageFile(content, key: Artwork.key(item.book, chapter), index: Int(page.index),
                                                 name: "\(item.book.title) - \(chapter.name) - \(page.number)")
    }

    func tell(_ text: String) {
        telling?.cancel()
        toast = text
        telling = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { toast = nil }
        }
    }

    func action(at point: CGPoint) -> TapAction {
        TapLayout.companion.of(value: Int32(settings.zones), mode: settings.mode.shared)
            .actionAt(x: Float(point.x), y: Float(point.y), invert: settings.invert.shared)
    }

    private func perform(_ effect: any ReaderEffect) {
        switch effect {
        case let effect as ReaderEffectLoadChapter: load(effect.chapter, opening: true)
        case let effect as ReaderEffectPreloadChapter: load(effect.chapter, opening: false)
        case let effect as ReaderEffectRefChapters: ReaderSupportKt.applyRefs(effect: effect)
        case let effect as ReaderEffectRebuildViewer:
            let mode = ReadingMode(effect.mode)
            viewer = mode.isStrip ? StripReader(model: self, mode: mode) : PagedReader(model: self, mode: mode)
            viewer?.refresh()
            send(ReaderEventViewerBuilt(generation: effect.generation))
        case let effect as ReaderEffectSetViewerChapters: viewer?.show(effect.window)
        case let effect as ReaderEffectMoveViewerToPage: viewer?.move(to: effect.page)
        case let effect as ReaderEffectCommitProgress:
            let page = Int(effect.pageIndex), count = effect.chapter.pages?.count ?? 0
            library?.record(item, chapters[Int(effect.chapter.chapter.id)], page: page, count: count, finished: effect.chapterFinished)
            library?.downloadAhead(item, page: page, count: count, next: state.window?.nextChapter.map { chapters[Int($0.chapter.id)] },
                                   copies: ChapterSkips(.standard).copies)
            if effect.chapterFinished { library?.finished(item, effect.readBack.map { chapters[$0.intValue] }) }
        case is ReaderEffectDeletePendingChapters: library?.deleteFinished()
        case let effect as ReaderEffectRestartReadTimer: reading = (effect.chapter.chapter.id, .now)
        case is ReaderEffectCommitHistory:
            if let (chapter, since) = reading {
                library?.addReadingTime(item, chapters[Int(chapter)], milliseconds: max(0, Date.now.millis - since.millis))
            }
            reading = nil
        case is ReaderEffectTrimViewer: viewer?.refresh()
        case let effect as ReaderEffectApplyOrientation: ScreenRotation.hold(Rotation(rawValue: Int(effect.orientation.flagValue)) ?? .free)
        case let effect as ReaderEffectShowReadingMode: tell(ReadingMode(effect.mode).title)
        case let effect as ReaderEffectOpenNoteEditor:
            send(ReaderEventShowDialog(dialog: ReaderDialogPageNote(chapterId: effect.chapterId, pageIndex: effect.pageIndex, note: "")))
        case is ReaderEffectShowMessage: notice = "The chapter couldn’t be opened."
        case let effect as ReaderEffectFinish: failure = effect.error?.message ?? "The chapter couldn’t be opened."
        default: break // Bookmarks and notes are saved by the screen.
        }
    }

    // MARK: Chapters

    private func load(_ chapter: ReaderChapter, opening: Bool) {
        let id = chapter.chapter.id
        if opening { self.opening = id }
        if chapter.state is ReaderChapterStateLoaded { return loaded(chapter) }
        guard loads[id] == nil else { return }
        chapter.state = ReaderChapterStateLoading.shared
        status[id] = .loading
        loads[id] = Task {
            do {
                let content = if let known = contents[id] { known }
                    else { try await ChapterContent.load(item.book, chapter: chapters[Int(id)], host: host) }
                try Task.checkCancellation()
                contents[id] = content
                let pages = (0..<content.count).map { ReaderPage(index: Int32($0), url: "", imageUrl: nil, stream: nil) }
                for page in pages { page.chapter = chapter }
                chapter.state = ReaderChapterStateLoaded(pages: pages)
                loads[id] = nil
                status[id] = nil
                loaded(chapter)
            } catch is CancellationError {
                loads[id] = nil
                status[id] = nil
            } catch {
                let reason = message(error)
                let error = KotlinThrowable(message: reason)
                chapter.state = ReaderChapterStateError(error: error)
                loads[id] = nil
                status[id] = .failed(reason)
                if self.opening == id {
                    self.opening = nil
                    send(ReaderEventChapterLoadFailed(chapter: chapter, error: error))
                } else {
                    send(ReaderEventAdjacentChapterLoadFailed(chapter: chapter, error: error))
                }
            }
        }
    }

    private func loaded(_ chapter: ReaderChapter) {
        let id = chapter.chapter.id
        guard opening == id else { return send(ReaderEventAdjacentChapterLoaded(chapter: chapter)) }
        opening = nil
        let position = library?.position(item.book, chapters[Int(id)])
        chapter.requestedPage = Int32(position?.finished == true ? 0 : max(0, position?.page ?? 0))
        send(ReaderEventChapterLoaded(chapter: chapter, requestedPage: chapter.requestedPage))
    }
}
