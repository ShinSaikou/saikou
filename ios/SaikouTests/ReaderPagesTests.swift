import CoreGraphics
import Foundation
import SaikouRuntime
import SaikouShared
import Testing
import UIKit
@testable import Saikou

// The shared reader has types of the same names.
private typealias ReadingMode = Saikou.ReadingMode
private typealias Chapter = SaikouRuntime.Chapter
private typealias Manga = SaikouRuntime.Manga

struct WidePageSizeTests {
    private static let wide: [(WidePages, CGSize)] = [
        (.whole, CGSize(width: 81, height: 40)),
        (.turned(left: false), CGSize(width: 40, height: 81)),
        (.turned(left: true), CGSize(width: 40, height: 81)),
        (.halves(leftFirst: true), CGSize(width: 40, height: 40)),
        (.stacked(leftFirst: false), CGSize(width: 40, height: 80)),
    ]

    @Test(arguments: wide)
    func theSizeOfAWidePageFollowsWhatBecomesOfIt(look: WidePages, size: CGSize) {
        #expect(look.size(of: CGSize(width: 81, height: 40)) == size)
    }

    @Test(arguments: wide.map(\.0))
    func aPageThatIsNotWideKeepsItsSize(look: WidePages) {
        for size in [CGSize(width: 40, height: 60), CGSize(width: 50, height: 50)] {
            #expect(look.size(of: size) == size)
        }
    }
}

struct ReadingModesTests {
    @Test func theStoredFormReadsBack() {
        let modes = ReadingModes([.strip, .leftToRight])
        #expect(ReadingModes(rawValue: modes.rawValue) == modes)
        #expect(ReadingModes(rawValue: "") == ReadingModes())
    }

    @Test func unknownNamesAreLeftOut() {
        let stored = "unknown," + ReadingMode.vertical.rawValue + ",another"
        #expect(ReadingModes(rawValue: stored) == ReadingModes([.vertical]))
    }

    @Test func eachModeIsSwitchedOnItsOwn() {
        var modes = ReadingModes()
        modes[.vertical] = true
        modes[.continuous] = true
        #expect(modes[.vertical] && modes[.continuous] && !modes[.strip])
        modes[.vertical] = false
        #expect(!modes[.vertical] && modes[.continuous])
    }
}

struct WidePageSettingTests {
    private func wide(_ mode: ReadingMode, splits: Bool = true, swaps: Bool = false, turns: Bool = false,
                      left: Bool = false) -> WidePages {
        ReaderSettings(mode: mode, splits: splits, swapsHalves: swaps, turns: turns, turnsLeft: left).wide
    }

    @Test(arguments: [(ReadingMode.leftToRight, true), (.rightToLeft, false), (.vertical, false)])
    private func theHalfReadFirstFollowsTheReadingMode(mode: ReadingMode, leftFirst: Bool) {
        #expect(wide(mode) == .halves(leftFirst: leftFirst))
        #expect(wide(mode, swaps: true) == .halves(leftFirst: !leftFirst))
    }

    @Test(arguments: [ReadingMode.strip, .continuous])
    private func onAStripTheRightHalfIsOnTopUnlessInverted(mode: ReadingMode) {
        #expect(wide(mode) == .stacked(leftFirst: false))
        #expect(wide(mode, swaps: true) == .stacked(leftFirst: true))
    }

    @Test(arguments: ReadingMode.allCases, [false, true])
    private func turningGoesBeforeSplitting(mode: ReadingMode, left: Bool) {
        #expect(wide(mode, turns: true, left: left) == .turned(left: left))
    }

    @Test func withBothOffPagesStayWhole() {
        #expect(wide(.rightToLeft, splits: false, swaps: true, left: true) == .whole)
    }
}

/// Red, green, blue of the four quarters of a picture: top left, top right, bottom left, bottom right.
private let red = [255, 0, 0], green = [0, 255, 0], blue = [0, 0, 255], white = [255, 255, 255], black = [0, 0, 0]

private func canvas(width: Int, height: Int, gray: Bool = false, _ draw: (CGContext) -> Void) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: (gray ? CGImageAlphaInfo.none : .noneSkipLast).rawValue))
    draw(context)
    return try #require(context.makeImage())
}

private func fill(_ context: CGContext, _ color: [Int], _ rect: CGRect) {
    context.setFillColor(UIColor(red: CGFloat(color[0]) / 255, green: CGFloat(color[1]) / 255,
                                 blue: CGFloat(color[2]) / 255, alpha: 1).cgColor)
    context.fill(rect)
}

/// Red and green above, blue and white below. CoreGraphics counts y from the bottom.
private func quarters(width: Int = 80, height: Int = 40) throws -> CGImage {
    try canvas(width: width, height: height) {
        let (w, h) = (width / 2, height / 2)
        fill($0, red, CGRect(x: 0, y: h, width: w, height: h))
        fill($0, green, CGRect(x: w, y: h, width: width - w, height: h))
        fill($0, blue, CGRect(x: 0, y: 0, width: w, height: h))
        fill($0, white, CGRect(x: w, y: 0, width: width - w, height: h))
    }
}

/// The color a quarter in from each corner, in the order of `quarters`.
private func corners(_ image: CGImage) throws -> [[Int]] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                         bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let (x, y) = (image.width / 4, image.height / 4)
    // The first row of the bytes is the top one.
    return [(x, y), (image.width - 1 - x, y), (x, image.height - 1 - y), (image.width - 1 - x, image.height - 1 - y)]
        .map { x, y in (0..<3).map { Int(bytes[(y * image.width + x) * 4 + $0]) } }
}

/// Colors can shift a little between color spaces.
private func expect(_ image: CGImage, _ colors: [[Int]], sourceLocation: SourceLocation = #_sourceLocation) throws {
    let found = try corners(image)
    let close = zip(found, colors).allSatisfy { zip($0, $1).allSatisfy { abs($0 - $1) < 60 } }
    #expect(close, "\(found) instead of \(colors)", sourceLocation: sourceLocation)
}

struct WidePagePictureTests {
    private func arranged(_ wide: WidePages, _ image: CGImage, second: Bool = false) async -> CGImage {
        await Artwork.shared.apply(PageLook(wide: wide), second: second, to: image).0
    }

    @Test func turningRightMovesTheTopLeftToTheTopRight() async throws {
        let image = await arranged(.turned(left: false), try quarters())
        #expect(image.width == 40 && image.height == 80)
        try expect(image, [blue, red, white, green])
    }

    @Test func turningLeftMovesTheTopLeftToTheBottomLeft() async throws {
        let image = await arranged(.turned(left: true), try quarters())
        #expect(image.width == 40 && image.height == 80)
        try expect(image, [green, white, red, blue])
    }

    @Test(arguments: [(true, false, true), (true, true, false), (false, false, false), (false, true, true)])
    func aSplitPageShowsTheHalfAskedFor(leftFirst: Bool, second: Bool, showsLeft: Bool) async throws {
        let image = await arranged(.halves(leftFirst: leftFirst), try quarters(), second: second)
        #expect(image.width == 40 && image.height == 40)
        try expect(image, showsLeft ? [red, red, blue, blue] : [green, green, white, white])
    }

    @Test(arguments: [(false, [green, green, white, white]), (true, [red, red, blue, blue])])
    func aStackedPageHasOneHalfAboveTheOther(leftFirst: Bool, upper: [[Int]]) async throws {
        let image = await arranged(.stacked(leftFirst: leftFirst), try quarters())
        #expect(image.width == 40 && image.height == 80)
        let top = try #require(image.cropping(to: CGRect(x: 0, y: 0, width: 40, height: 40)))
        let bottom = try #require(image.cropping(to: CGRect(x: 0, y: 40, width: 40, height: 40)))
        try expect(top, upper)
        try expect(bottom, leftFirst ? [green, green, white, white] : [red, red, blue, blue])
    }

    @Test(arguments: [WidePages.turned(left: false), .halves(leftFirst: true), .stacked(leftFirst: true)])
    func aHighPageIsLeftAlone(wide: WidePages) async throws {
        let image = await arranged(wide, try quarters(width: 40, height: 80), second: true)
        #expect(image.width == 40 && image.height == 80)
        try expect(image, [red, green, blue, white])
    }

    @Test(arguments: [WidePages.turned(left: false), .stacked(leftFirst: true)])
    func aGrayPageCanBeArranged(wide: WidePages) async throws {
        // Black on the left, white on the right.
        let source = try canvas(width: 80, height: 40, gray: true) {
            $0.setFillColor(gray: 0, alpha: 1)
            $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            $0.setFillColor(gray: 1, alpha: 1)
            $0.fill(CGRect(x: 40, y: 0, width: 40, height: 40))
        }
        let image = await arranged(wide, source)
        #expect(image.width == 40 && image.height == 80)
        // Turned right the left side is on top, and stacked left first it is too.
        try expect(image, [black, black, white, white])
    }

    @Test(arguments: [false, true])
    func marginsAreCroppedFromEachHalfAfterTheSplit(second: Bool) async throws {
        let source = try canvas(width: 200, height: 100) {
            fill($0, white, CGRect(x: 0, y: 0, width: 200, height: 100))
            fill($0, black, CGRect(x: 25, y: 20, width: 50, height: 60))
            fill($0, black, CGRect(x: 120, y: 10, width: 60, height: 80))
        }
        let half = try #require(source.cropping(to: CGRect(x: second ? 100 : 0, y: 0, width: 100, height: 100)))
        let expected = await Artwork.shared.apply(PageLook(crop: true), to: half).0
        let image = await Artwork.shared.apply(PageLook(wide: .halves(leftFirst: true), crop: true), second: second, to: source).0
        #expect(expected.width < 100 && expected.height < 100)
        #expect(image.width == expected.width && image.height == expected.height)
    }
}

private func readerPages(_ count: Int) -> [ReaderPage] {
    let chapter = ReaderSupportKt.readerChapter(id: 0, url: "/1", name: "1", number: 1, scanlator: nil)
    return (0..<count).map {
        let page = ReaderPage(index: Int32($0), url: "", imageUrl: nil, stream: nil)
        page.chapter = chapter
        return page
    }
}

private func numbers(_ items: [Any]) -> [[Int]] { items.map { ReaderItem($0).pages.map { Int($0.index) } } }

struct ReaderItemTests {
    @Test func aWidePageGetsASecondHalfAfterIt() {
        let items = ReaderItem.halves(readerPages(3)) { $0.index == 1 }.map(ReaderItem.init)
        #expect(items.map { Int($0.page!.index) } == [0, 1, 1, 2])
        #expect(items.map { $0.page is InsertPage } == [false, false, true, false])
        #expect(items[2].key == .page(chapter: 0, index: 1, half: true))
        #expect(items[2].page?.number == items[1].page?.number)
    }

    @Test func pagesOfUnknownSizeStaySingle() {
        #expect(numbers(ReaderItem.halves(readerPages(3)) { _ in nil }) == [[0], [1], [2]])
    }

    @Test(arguments: [(false, [[0], [1, 2], [3, 4]]), (true, [[0, 1], [2, 3], [4]])])
    func pagesPairAsInABookAndShiftMovesThePairs(shift: Bool, expected: [[Int]]) {
        #expect(numbers(ReaderItem.spreads(readerPages(5), shift: shift) { _ in false }) == expected)
        // A page not measured yet pairs as a narrow one.
        #expect(numbers(ReaderItem.spreads(readerPages(5), shift: shift) { _ in nil }) == expected)
    }

    @Test func aWidePageStandsAlone() {
        #expect(numbers(ReaderItem.spreads(readerPages(6), shift: false) { $0.index == 2 }) == [[0], [1], [2], [3, 4], [5]])
    }

    @Test func aPageItsHalfAndASpreadHaveKeysOfTheirOwnAndAllShowThePage() {
        let pages = readerPages(3)
        let split = ReaderItem.halves(pages) { $0.index == 1 }.map(ReaderItem.init)
        let spread = ReaderItem.spreads(pages, shift: false) { _ in false }.map(ReaderItem.init)[1]
        let items = [split[1], split[2], spread]
        #expect(Set(items.map(\.key)).count == 3)
        #expect(items.allSatisfy { $0.shows(pages[1]) })
        #expect(!split[0].shows(pages[1]))
        #expect(spread.shows(pages[2]))
        #expect(spread.pages.map { Int($0.index) } == [1, 2])
    }

    @Test func theCardBetweenChaptersHasNoPages() {
        let pages = readerPages(1)
        let card = ReaderItem(ChapterTransition.Next(from: pages[0].chapter, to: nil))
        #expect(card.pages.isEmpty)
        #expect(card.page == nil)
        #expect(!card.shows(pages[0]))
    }
}

@MainActor
struct SheetViewTests {
    @Test func aSingleSheetHasThePagesSize() {
        #expect(SheetView.size([CGSize(width: 30, height: 50)]) == CGSize(width: 30, height: 50))
        #expect(SheetView.size([]) == nil)
    }

    @Test func theHigherPageIsScaledDownToTheLowerOne() {
        let sizes = [CGSize(width: 100, height: 200), CGSize(width: 60, height: 100)]
        #expect(SheetView.size(sizes) == CGSize(width: 110, height: 100))
        #expect(SheetView.size(sizes.reversed()) == CGSize(width: 110, height: 100))
    }

    @Test func twoPicturesTouchAndCoverTheSheetOnWholePixels() throws {
        let sheet = SheetView(pages: 2)
        sheet.sizes = [CGSize(width: 100, height: 300), CGSize(width: 200, height: 300)]
        sheet.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.addSubview(sheet)
        window.isHidden = false
        defer { window.isHidden = true }
        sheet.layoutIfNeeded()
        let (left, right) = (sheet.pictures[0].frame, sheet.pictures[1].frame)
        let scale = sheet.traitCollection.displayScale
        // UIKit stores a frame as its center and size, so edges come back a rounding error off.
        #expect(left.minX == 0 && abs(right.maxX - 100) < 0.001)
        #expect(abs(left.maxX - right.minX) < 0.001)
        #expect(abs(left.width - 100.0 / 3) <= 1 / scale)
        #expect(left.height == 100 && right.height == 100)
        #expect(abs(left.maxX * scale - (left.maxX * scale).rounded()) < 0.001)
    }
}

/// The reader's settings are read from the app's own, hence one at a time.
@MainActor @Suite(.serialized)
final class StoredPageSettingTests {
    private static let keys = [Experiments.twoPages, "reader.twoPagesShifted", "reader.split", "reader.turnWide",
                               "reader.strip.split", "reader.strip.turnWide"]
    private let before = StoredPageSettingTests.keys.map { UserDefaults.standard.object(forKey: $0) }

    init() { for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) } }

    isolated deinit {
        for (key, value) in zip(Self.keys, before) { UserDefaults.standard.set(value, forKey: key) }
    }

    private func settings(_ id: String, _ mode: ReadingMode = .rightToLeft) -> ReaderSettings {
        StoredReaderSettings().settings(id, mode: mode, rotation: .free, night: false)
    }

    @Test func shiftingMovesOneTitlesPairsAndShiftingAgainPutsThemBack() {
        UserDefaults.standard.set(true, forKey: Experiments.twoPages)
        StoredReaderSettings().shift("alpha")
        #expect(settings("alpha").shifted)
        #expect(!settings("beta").shifted)
        StoredReaderSettings().shift("beta")
        #expect(settings("alpha").shifted && settings("beta").shifted)
        StoredReaderSettings().shift("alpha")
        #expect(!settings("alpha").shifted && settings("beta").shifted)
    }

    @Test func nothingIsShiftedWhileTwoPagesAreSwitchedOff() {
        StoredReaderSettings().shift("alpha")
        #expect(!settings("alpha").shifted)
        UserDefaults.standard.set(true, forKey: Experiments.twoPages)
        #expect(settings("alpha").shifted)
    }

    @Test func theStripSplitsAndTurnsOnItsOwn() {
        UserDefaults.standard.set(true, forKey: "reader.strip.split")
        UserDefaults.standard.set(true, forKey: "reader.turnWide")
        #expect(settings("alpha", .strip).splits && !settings("alpha", .strip).turns)
        #expect(!settings("alpha").splits && settings("alpha").turns)
    }
}

@MainActor
struct SpreadProgressTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test(arguments: [true, false])
    func theChapterIsFinishedBeforeItsLastPageOnlyWhenSaidSo(_ finished: Bool) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let chapter = Chapter(url: "/1", name: "1", chapterNumber: 1)
        let item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/a", title: "Alpha")),
                           chapters: [chapter], added: .now)
        #expect(library.save(item))
        library.record(item, chapter, page: 3, count: 5, finished: finished)
        let position = try #require(library.position(item.book, chapter))
        #expect(position.finished == finished)
        #expect(position.page == 3)
        library.record(item, chapter, page: 4, count: 5)
        #expect(library.position(item.book, chapter)?.finished == true)
    }
}

/// The reader on a downloaded chapter, its pages in a window.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
final class PagedSpreadReaderTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let book = Book(source: .restored(id: 1, name: "Test"),
                            manga: Manga(url: "/pages-" + UUID().uuidString, title: "First Lantern"))
    private let chapter = Chapter(url: "/1", name: "1", chapterNumber: 1)
    private let library: Library
    private var model: ReaderModel?
    private var window: UIWindow?

    init() {
        library = Library(folder: folder)
        library.downloadRules = { DownloadRules() }
        library.updateRules = { UpdateRules() }
    }

    isolated deinit {
        model?.finish()
        window?.isHidden = true
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: Artwork.downloads.appending(path: Artwork.key(book, chapter)))
    }

    /// Stores a chapter of `count` pages, those in `wide` wider than high, and opens the reader on it.
    private func open(count: Int, wide: Set<Int> = [], _ settings: ReaderSettings) async throws -> (ReaderModel, PagedReader) {
        let saved = Artwork.downloads.appending(path: Artwork.key(book, chapter))
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        for index in 0..<count {
            let size = wide.contains(index) ? (80, 60) : (40, 60)
            let image = try quarters(width: size.0, height: size.1)
            try #require(UIImage(cgImage: image).pngData()).write(to: saved.appending(path: "\(index)"))
        }
        try JSONEncoder().encode(count).write(to: saved.appending(path: "count"))
        let item = Listing(book: book, chapters: [chapter], added: .now)
        #expect(library.save(item))

        let model = ReaderModel(item: item, chapter: chapter)
        self.model = model
        model.library = library
        model.settings = settings
        model.open([chapter], host: nil)
        try await wait { model.ready && model.viewer is PagedReader }
        let viewer = try #require(model.viewer as? PagedReader)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        self.window = window
        viewer.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        window.addSubview(viewer)
        window.isHidden = false
        viewer.layoutIfNeeded()
        return (model, viewer)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }

    private var settings: ReaderSettings {
        ReaderSettings(mode: .leftToRight, animates: false, tellsMode: false, zoomsWide: false, pansWide: false)
    }

    private func pages(_ model: ReaderModel) throws -> [ReaderPage] {
        try #require((model.state.window?.currChapter.state as? ReaderChapterStateLoaded)?.pages)
    }

    /// The page on screen, or the left one of two.
    private func shown(_ viewer: PagedReader) throws -> ReaderPage {
        viewer.layoutIfNeeded()
        return try #require(viewer.page(at: CGPoint(x: viewer.bounds.minX + viewer.bounds.width / 4, y: viewer.bounds.midY)))
    }

    private func step(_ viewer: PagedReader, _ action: TapAction) throws -> String {
        viewer.perform(action)
        let page = try shown(viewer)
        return "\(page.index)" + (page is InsertPage ? "b" : "")
    }

    @Test func bothHalvesOfASplitPageAreSteppedThroughUnderOneNumber() async throws {
        var split = settings
        split.splits = true
        let (model, viewer) = try await open(count: 4, wide: [1], split)
        let pages = try pages(model)
        try await wait { model.images.isWide(pages[1]) == true }
        #expect(try step(viewer, .next) == "1")
        #expect(model.page == 1)
        #expect(try step(viewer, .next) == "1b")
        #expect(model.page == 1 && model.pageCount == 4)
        #expect(try step(viewer, .next) == "2")
        #expect(model.page == 2)
        #expect(try step(viewer, .prev) == "1b")
        #expect(model.page == 1)
    }

    @Test func theLastSpreadFinishesTheChapterAndKeepsTheEarlierPage() async throws {
        var two = settings
        (two.two, two.twoPages) = (true, .always)
        let (model, viewer) = try await open(count: 5, two)
        #expect(try step(viewer, .next) == "1")
        #expect(model.page == 1 && model.lastPage == 2)
        #expect(library.position(book, chapter)?.finished != true)
        viewer.perform(.next)
        #expect(model.page == 3)
        #expect(model.state.spreadLastPage?.intValue == 4)
        try await wait { library.position(book, chapter)?.finished == true }
        #expect(library.position(book, chapter)?.page == 3)
    }

    @Test func aWidePageStandsAloneOnceItIsMeasured() async throws {
        var two = settings
        (two.two, two.twoPages, two.splits) = (true, .always, true)
        let (model, viewer) = try await open(count: 4, wide: [1], two)
        let pages = try pages(model)
        try await wait { model.images.isWide(pages[1]) == true }
        #expect(try step(viewer, .next) == "1")
        #expect(model.lastPage == 1)
        #expect(try step(viewer, .next) == "2")
        #expect(model.lastPage == 3)
    }
}
