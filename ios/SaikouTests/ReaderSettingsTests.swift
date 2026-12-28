import CoreGraphics
import Foundation
import SaikouRuntime
import Testing
import UIKit
@testable import Saikou

struct ReaderMigrationTests {
    private func withSettings(_ body: (UserDefaults) throws -> Void) throws {
        let name = "ReaderMigrationTests-" + UUID().uuidString
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        try body(settings)
    }

    @Test func switchedOffTapsReachTheStripToo() throws {
        try withSettings { settings in
            settings.set(false, forKey: "reader.taps")
            StoredReaderSettings.migrate(settings)
            #expect(TapZones.names[settings.integer(forKey: "reader.strip.zones")] == "Disabled")
        }
    }

    @Test func theWhiteSwitchBecomesTheBackground() throws {
        try withSettings { settings in
            settings.set(true, forKey: "reader.white")
            StoredReaderSettings.migrate(settings)
            #expect(settings.object(forKey: "reader.background") as? Int == ReaderBackground.white.rawValue)
            #expect(settings.object(forKey: "reader.white") == nil)
        }
    }

    @Test func sharedSettingsAreCopiedToTheStripOnce() throws {
        try withSettings { settings in
            settings.set(2, forKey: "reader.zones")
            settings.set("both", forKey: "reader.invert")
            settings.set(true, forKey: "reader.crop")
            StoredReaderSettings.migrate(settings)
            #expect(settings.integer(forKey: "reader.strip.zones") == 2)
            #expect(settings.string(forKey: "reader.strip.invert") == "both")
            #expect(settings.bool(forKey: "reader.strip.crop"))

            settings.set(3, forKey: "reader.zones")
            settings.set("none", forKey: "reader.invert")
            settings.set(false, forKey: "reader.crop")
            StoredReaderSettings.migrate(settings)
            #expect(settings.integer(forKey: "reader.strip.zones") == 2)
            #expect(settings.string(forKey: "reader.strip.invert") == "both")
            #expect(settings.bool(forKey: "reader.strip.crop"))
        }
    }
}

@MainActor
struct ReaderSessionTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let book = Book(source: .restored(id: 1, name: "Test"),
                            manga: Manga(url: "/session-" + UUID().uuidString, title: "Series"))

    private func chapter(_ url: String, _ number: Double, _ group: String? = nil) -> Chapter {
        Chapter(url: url, name: url, chapterNumber: number, scanlator: group)
    }

    /// Chapters are listed newest first, as sources give them.
    private var three: [Chapter] { [chapter("/3", 3), chapter("/2", 2), chapter("/1", 1)] }

    private func session(_ item: Listing, from opened: Chapter, _ skips: ChapterSkips = ChapterSkips(),
                         offline: Bool = false, library: Library? = nil) -> [String] {
        item.session(from: opened, skips: skips, offline: offline, library: library ?? Library(folder: folder),
                     downloads: Downloads()).map(\.url)
    }

    /// Marks a chapter as downloaded for as long as `body` runs.
    private func downloaded(_ chapter: Chapter, _ body: () throws -> Void) throws {
        let saved = Artwork.downloads.appending(path: Artwork.key(book, chapter))
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: saved) }
        try body()
    }

    @Test func followsTheTitlesSortButAlwaysAscending() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let chapters = [chapter("/2", 2), chapter("/3", 3), chapter("/1", 1)]
        var item = Listing(book: book, chapters: chapters)
        #expect(session(item, from: chapters[0]) == ["/1", "/3", "/2"])
        var display = item.chapterDisplay
        display.order = .number
        display.ascending = false
        item.setDisplay(display, clock: 1)
        #expect(session(item, from: chapters[0]) == ["/1", "/2", "/3"])
    }

    @Test func leavesOutHiddenGroups() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let chapters = [chapter("/3", 3, "A"), chapter("/2", 2, "B"), chapter("/1", 1)]
        var item = Listing(book: book, chapters: chapters)
        item.excludedScanlators = ["B"]
        #expect(session(item, from: chapters[0], ChapterSkips(filtered: false)) == ["/1", "/3"])
    }

    @Test func skipsReadChaptersWhenAsked() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let item = Listing(book: book, chapters: three, added: .now)
        #expect(library.save(item))
        library.mark(item, item.chapters[1], read: true)
        #expect(session(item, from: three[2], ChapterSkips(read: true), library: library) == ["/1", "/3"])
        #expect(session(item, from: three[2], library: library) == ["/1", "/2", "/3"])
    }

    @Test(arguments: [ChapterDisplay.Rule.unread, .bookmarked, .downloaded])
    func skipsWhatTheChapterFilterHides(rule: ChapterDisplay.Rule) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        var item = Listing(book: book, chapters: three, added: .now)
        var display = item.chapterDisplay
        display[rule] = .include
        item.setDisplay(display, clock: 1)
        #expect(library.save(item))
        // Only the newest chapter, besides the opened one, passes each filter.
        library.mark(item, three[1], read: true)
        library.bookmark(item, three[0])
        try downloaded(three[0]) {
            #expect(session(item, from: three[2], library: library) == ["/1", "/3"])
            #expect(session(item, from: three[2], ChapterSkips(filtered: false), library: library) == ["/1", "/2", "/3"])
        }
    }

    @Test(arguments: [("/1b", ["/1b", "/2b", "/3c", "/x", "/y"]), ("/2a", ["/1a", "/2a", "/3c", "/x", "/y"])])
    func keepsOneCopyOfEachNumber(opened: String, expected: [String]) {
        defer { try? FileManager.default.removeItem(at: folder) }
        // Source order reversed is the reading order: a before b, c before d.
        let chapters = [chapter("/y", -1), chapter("/x", -1), chapter("/3d", 3, "D"), chapter("/3c", 3, "C"),
                        chapter("/2b", 2, "B"), chapter("/2a", 2, "A"), chapter("/1b", 1, "B"), chapter("/1a", 1, "A")]
        let item = Listing(book: book, chapters: chapters)
        let start = chapters.first { $0.url == opened }!
        #expect(session(item, from: start, ChapterSkips(copies: true)) == expected)
        #expect(session(item, from: start).count == chapters.count)
    }

    @Test func offlineKeepsDownloadedChapters() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = Listing(book: book, chapters: three)
        try downloaded(three[0]) {
            #expect(session(item, from: three[2], offline: true) == ["/1", "/3"])
        }
    }

    @Test func alwaysKeepsTheOpenedChapter() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let chapters = [chapter("/3", 3), chapter("/2", 2, "B"), chapter("/1", 1)]
        var item = Listing(book: book, chapters: chapters)
        item.excludedScanlators = ["B"]
        #expect(session(item, from: chapters[1], offline: true) == ["/2"])
    }

    @Test func anUnlistedChapterIsReadAlone() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = Listing(book: book, chapters: three)
        #expect(session(item, from: chapter("/gone", 4)) == ["/gone"])
    }
}

struct ReaderChoiceTests {
    @Test func rotationAndReadingModeShareTheViewerFlags() {
        var item = Listing(book: Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/s", title: "S")), chapters: [])
        item.android = AndroidMetadata(fields: ["viewer": .int(0x40)])
        #expect(item.rotation == nil)
        item.setReadingMode(.vertical, clock: 1)
        item.setRotation(.landscape, clock: 2)
        #expect(item.viewer == 0x5B)
        #expect(item.rotation == .landscape)
        #expect(item.readingMode == .vertical)
        #expect(item.android?.fields["displayModifiedAt"] == .int(2))
        item.setRotation(.landscape, clock: 3)
        #expect(item.android?.fields["displayModifiedAt"] == .int(2))
        item.setReadingMode(nil, clock: 4)
        #expect(item.viewer == 0x58)
        item.setReadingMode(.vertical, clock: 5)
        item.setRotation(nil, clock: 6)
        #expect(item.viewer == 0x43)
    }

    @Test(arguments: zip(ReadingMode.allCases, [ZoomStart.left, .right, .center, .center, .center]))
    func automaticZoomStartFollowsTheReadingMode(mode: ReadingMode, side: ZoomStart) {
        #expect(ZoomStart.automatic.side(mode) == side)
        #expect(ZoomStart.left.side(mode) == .left)
        #expect(ZoomStart.right.side(mode) == .right)
        #expect(ZoomStart.center.side(mode) == .center)
    }

    @Test func filterColorPartsAreOneByteEach() {
        var color = FilterColor(0x11223344)
        #expect(FilterColor.Part.allCases.map { color[$0] } == [0x22, 0x33, 0x44, 0x11])
        color[.green] = 0xAB
        #expect(color.value == 0x1122AB44)
        color[.alpha] = 0xFF
        #expect(color.value == 0xFF22AB44)
    }
}

/// A picture `top` above and `bottom` below its middle.
private func picture(top: UIColor, bottom: UIColor, width: Int = 40, height: Int = 60) throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(bottom.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
    context.setFillColor(top.cgColor)
    context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
    return try #require(context.makeImage())
}

/// Red, green and blue of the middle of a picture.
private func middle(_ image: CGImage) throws -> [Int] {
    var bytes = [UInt8](repeating: 0, count: 4)
    let context = try #require(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 4, width: image.width, height: image.height))
    return bytes.prefix(3).map(Int.init)
}

struct PageLookTests {
    private let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1)

    @Test func grayTakesTheColorAway() async throws {
        let (image, margins) = await Artwork.shared.apply(PageLook(gray: true), to: try picture(top: red, bottom: red))
        let pixel = try middle(image)
        #expect(pixel.max()! - pixel.min()! < 4, "\(pixel)")
        #expect(margins == nil)
    }

    @Test func invertedTurnsTheColorsAround() async throws {
        let (image, _) = await Artwork.shared.apply(PageLook(inverted: true), to: try picture(top: red, bottom: red))
        let pixel = try middle(image)
        #expect(pixel[0] < 4 && pixel[1] > 251 && pixel[2] > 251, "\(pixel)")
    }

    @Test func marginsTellTheDarkHalf() async throws {
        let page = try picture(top: .black, bottom: .white)
        let (_, margins) = await Artwork.shared.apply(PageLook(margins: true), to: page)
        #expect(margins == PageMargins(top: true, bottom: false))
        let (_, inverted) = await Artwork.shared.apply(PageLook(inverted: true, margins: true), to: page)
        #expect(inverted == PageMargins(top: false, bottom: true))
    }
}

@MainActor
struct ChosenCoverTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let book = Book(source: .restored(id: 1, name: "Test"),
                            manga: Manga(url: "/cover-" + UUID().uuidString, title: "Series"))

    private func png() throws -> Data {
        let green = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        return try #require(UIImage(cgImage: picture(top: green, bottom: green, width: 20, height: 30)).pngData())
    }

    /// The picture is kept outside the test's folder.
    private func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
        Task { [book] in try? await Artwork.shared.chooseCover(nil, for: book) }
    }

    @Test func aChosenPictureIsTheCoverWithoutASource() async throws {
        defer { cleanUp() }
        let library = Library(folder: folder)
        let data = try png()
        #expect(await library.chooseCover(data, for: book))
        #expect(await Artwork.shared.hasChosenCover(book))
        #expect(library.coverEdits[book.id] == 1)
        let cover = try await Artwork.shared.cover(book, host: nil)
        #expect(cover.width == 20 && cover.height == 30)
        let file = try await Artwork.shared.coverFile(book, host: nil)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try Data(contentsOf: file) == data)
    }

    @Test func choosingNothingGoesBackToTheSources() async throws {
        defer { cleanUp() }
        let library = Library(folder: folder)
        #expect(await library.chooseCover(try png(), for: book))
        _ = try await Artwork.shared.cover(book, host: nil)
        #expect(await library.chooseCover(nil, for: book))
        #expect(await Artwork.shared.hasChosenCover(book) == false)
        #expect(library.coverEdits[book.id] == 2)
        // This title's source gives no cover, so nothing is left to show.
        await #expect(throws: (any Error).self) { try await Artwork.shared.cover(book, host: nil) }
    }

    @Test func garbageChangesNothing() async throws {
        defer { cleanUp() }
        let library = Library(folder: folder)
        #expect(await library.chooseCover(Data("not a picture".utf8), for: book) == false)
        #expect(await Artwork.shared.hasChosenCover(book) == false)
        #expect(library.coverEdits[book.id] == nil)
        #expect(await library.chooseCover(try png(), for: book))
        #expect(await library.chooseCover(Data("not a picture".utf8), for: book) == false)
        #expect(library.coverEdits[book.id] == 1)
        #expect(try await Artwork.shared.cover(book, host: nil).width == 20)
    }

    @Test func removingFromTheLibraryDropsTheChosenPicture() async throws {
        defer { cleanUp() }
        let library = Library(folder: folder)
        let item = Listing(book: book, chapters: [], added: .now)
        #expect(library.save(item))
        #expect(await library.chooseCover(try png(), for: book))
        library.remove(item)
        for _ in 0..<50 where await Artwork.shared.hasChosenCover(book) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await Artwork.shared.hasChosenCover(book) == false)
    }
}
