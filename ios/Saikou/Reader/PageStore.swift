import Observation
import SaikouShared
import UIKit

/// A decoded page, in slices no taller than a layer can hold.
@MainActor final class PageImage {
    let size: CGSize
    let slices: [(image: CGImage, top: CGFloat, bottom: CGFloat)]

    init(_ image: CGImage) {
        size = CGSize(width: image.width, height: image.height)
        let limit = 4096
        slices = image.height <= limit ? [(image, 0, 1)] : stride(from: 0, to: image.height, by: limit).compactMap { top in
            let height = min(limit, image.height - top)
            guard let part = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height)) else { return nil }
            return (part, CGFloat(top) / CGFloat(image.height), CGFloat(top + height) / CGFloat(image.height))
        }
    }
}

/// What is done to a page between its file and the screen.
struct PageLook: Equatable {
    var crop = false
    var gray = false
    var inverted = false
    /// Finds out what color the page's edges have, for the automatic background.
    var margins = false
}

/// Whether a page is dark at its edges, above and below its middle.
struct PageMargins: Equatable {
    let top: Bool
    let bottom: Bool
}

/// One page as the views see it. Views read it in `updateProperties`, so a change redraws them.
@MainActor @Observable final class PageSlot {
    @ObservationIgnored fileprivate(set) var page: ReaderPage
    fileprivate(set) var image: PageImage?
    /// In pixels. Kept once known, so the strip's layout holds after the image is let go.
    fileprivate(set) var size: CGSize?
    fileprivate(set) var margins: PageMargins?
    fileprivate(set) var failure: String?

    fileprivate init(_ page: ReaderPage) { self.page = page }
}

/// Loads the pages around the one on screen: those close by are decoded, the ones further ahead only
/// fetched to disk. Everything outside that window is let go.
@MainActor final class PageStore {
    private struct Job {
        let slot: PageSlot
        let decode: Bool
    }

    var look = PageLook() {
        didSet {
            guard look != oldValue else { return }
            for task in running.values { task.cancel() }
            for slot in slots.values where slot.image != nil { slot.image = nil }
            pump()
        }
    }
    /// The chapter's content and its key in the artwork caches.
    var content: (Int64) -> (ChapterContent, String)? = { _ in nil }
    /// A page's size became known or changed.
    var resized: () -> Void = {}

    private var slots: [ReaderItem.Key: PageSlot] = [:]
    private var jobs: [Job] = []
    private var running: [ReaderItem.Key: Task<Void, Never>] = [:]
    private var fetched = Set<ReaderItem.Key>()
    private let parallel = 3

    func slot(_ page: ReaderPage) -> PageSlot {
        let key = page.key
        if let slot = slots[key] {
            if slot.page !== page {
                slot.page = page
                if slot.failure != nil { page.status = PageStateError(error: KotlinThrowable(message: slot.failure)) }
            }
            return slot
        }
        let slot = PageSlot(page)
        slots[key] = slot
        return slot
    }

    /// `pages` in reading order, of which those in `visible` are on screen. An empty range stands
    /// between two pages, on a chapter's card.
    func focus(_ pages: [ReaderPage], visible: Range<Int>, window: PreloadPolicy.Window) {
        let (ahead, behind, fetch) = (Int(window.decodeAhead), Int(window.decodeBehind), Int(window.fetchAhead))
        let end = visible.upperBound
        var order = Array(visible)
        for step in 0..<max(ahead, behind) {
            if step < ahead { order.append(end + step) }
            if step < behind { order.append(visible.lowerBound - 1 - step) }
        }
        jobs = order.filter(pages.indices.contains).map { Job(slot: slot(pages[$0]), decode: true) }
        let kept = Set(jobs.map(\.slot.page.key))
        if fetch > ahead {
            jobs += (end + ahead..<end + fetch).filter(pages.indices.contains).map { Job(slot: slot(pages[$0]), decode: false) }
        }
        let wanted = Set(jobs.map(\.slot.page.key))
        for (key, task) in running where !wanted.contains(key) { task.cancel() }
        for (key, slot) in slots where slot.image != nil && !kept.contains(key) { slot.image = nil }
        pump()
    }

    func retry(_ slot: PageSlot) {
        slot.failure = nil
        slot.page.status = PageStateQueue.shared
        pump()
    }

    func stop() {
        jobs = []
        for task in running.values { task.cancel() }
        for slot in slots.values { slot.image = nil }
    }

    private func pump() {
        for job in jobs where running.count < parallel {
            let key = job.slot.page.key
            let done = job.decode ? job.slot.image != nil || job.slot.failure != nil : fetched.contains(key)
            if !done, running[key] == nil { start(job, key: key) }
        }
    }

    private func start(_ job: Job, key: ReaderItem.Key) {
        guard case .page(let chapter, let index) = key, let (content, folder) = content(chapter) else { return }
        let slot = job.slot
        let look = look
        running[key] = Task {
            do {
                if job.decode {
                    let original = try await Artwork.shared.page(content, key: folder, index: index)
                    let (image, margins) = await Artwork.shared.apply(look, to: original)
                    try Task.checkCancellation()
                    let size = CGSize(width: image.width, height: image.height)
                    let changed = slot.size != size
                    slot.size = size
                    slot.margins = margins
                    slot.image = PageImage(image)
                    slot.page.status = PageStateReady.shared
                    if changed { resized() }
                } else {
                    let size = try await Artwork.shared.fetch(content, key: folder, index: index)
                    try Task.checkCancellation()
                    if slot.size == nil, let size {
                        slot.size = size
                        resized()
                    }
                }
                fetched.insert(key)
            } catch is CancellationError {
            } catch {
                // A page that fails ahead of time is tried again when it comes close.
                if job.decode {
                    slot.failure = message(error)
                    slot.page.status = PageStateError(error: KotlinThrowable(message: slot.failure))
                } else { fetched.insert(key) }
            }
            running[key] = nil
            pump()
        }
    }
}
