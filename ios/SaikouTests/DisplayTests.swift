import CoreGraphics
import Foundation
import SaikouRuntime
import Testing
import UIKit
@testable import Saikou

struct DisplayTests {
    @Test func perTitleChapterSettings() {
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/series", title: "Series"))
        let chapters = [Chapter(url: "/2", name: "Beta", dateUpload: 2, chapterNumber: 2),
                        Chapter(url: "/1", name: "Alpha", dateUpload: 3, chapterNumber: 1)]
        var listing = Listing(book: book, chapters: chapters)
        listing.android = AndroidMetadata(fields: ["viewer": .int(0x25), "chapterFlags": .int(0x4000)])
        #expect(listing.readingMode == .continuous)
        listing.setReadingMode(.leftToRight, clock: 10)
        #expect(listing.viewer == 0x21)
        listing.setReadingMode(nil, clock: 11)
        #expect(listing.viewer == 0x20)
        #expect(listing.readingMode == nil)
        var options = listing.chapterDisplay
        options[.downloaded] = .exclude
        options[.unread] = .include
        options[.bookmarked] = .include
        options.ascending = true
        options.numbers = true
        options.grouped = true
        options.order = .number
        options.excluded = ["A"]
        listing.setDisplay(options, clock: 12)
        #expect(listing.chapterDisplay == options)
        #expect(listing.chapterDisplay.flags == 0x304133)
        #expect(listing.android?.fields["displayModifiedAt"] == .int(12))
        #expect(options.ordered(chapters).first?.url == "/1")
        #expect(options.title(chapters[0]) == "Chapter 2")
        options.order = .upload
        #expect(options.ordered(chapters).first?.url == "/2")
        options.order = .alphabet
        #expect(options.ordered(chapters).first?.url == "/1")
        options[.downloaded] = .any
        #expect(options[.bookmarked] == .include)
        #expect(options[.unread] == .include)
    }

    @Test @MainActor func perTitleSettingsPersistWithoutChangingOtherEntries() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let source = Source.restored(id: 1, name: "Test")
        let chapters = [Chapter(url: "/2", name: "Two", scanlator: "A"), Chapter(url: "/1", name: "One", scanlator: "B")]
        var a = Listing(book: Book(source: source, manga: Manga(url: "/a", title: "A")), chapters: chapters, added: .now)
        let b = Listing(book: Book(source: source, manga: Manga(url: "/b", title: "B")), chapters: chapters, added: .now)
        a.updates = ["/1": .now, "/2": .now]
        #expect(library.save(a))
        #expect(library.save(b))
        var options = ChapterDisplay(excluded: ["A"])
        options[.bookmarked] = .exclude
        a.setDisplay(options, clock: 10)
        #expect(library.save(a))
        a.modeBinding(library).wrappedValue = .strip
        let restored = Library(folder: folder)
        let first = try #require(restored.listings[a.id])
        let second = try #require(restored.listings[b.id])
        #expect(first.readingMode == .strip)
        #expect(first.chapterDisplay == options)
        #expect(first.chapters.count == 2)
        #expect(first.forReading(downloadedOnly: false, downloads: Downloads()).chapters.map(\.url) == ["/1"])
        #expect(restored.updates().map(\.chapter.url) == ["/1"])
        #expect(second.readingMode == nil)
        #expect(second.chapterDisplay == ChapterDisplay())
    }

    @Test func tabIconsExist() {
        for tab in AppTab.allCases {
            for selected in [true, false] {
                let name = tab.icon(selected: selected)
                #expect(UIImage(named: name) != nil, "Missing tab icon \(name)")
            }
        }
    }

    @Test @MainActor func displayUsesCurrentProgress() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(folder: root)
        let downloads = Downloads()
        let files = ["Volume 10", "Volume 2"].map {
            Listing(book: Book(filename: $0, title: $0, pages: 8),
                    chapters: [.local(filename: $0, title: $0)], added: .now)
        }
        let manga = Manga(url: "/series", title: "Series", author: "Example author", genre: "Mystery")
        let book = Book(source: .restored(id: 1, name: "Test"), manga: manga)
        let remote = Listing(book: book, chapters: [Chapter(url: "/1", name: "Chapter one")], added: .now)
        var options = LibraryDisplay()
        func titles(_ query: String = "", offline: Bool = false) -> [String] {
            options.books(files + [remote], library: library, downloads: downloads, search: query,
                          downloadedOnly: offline).map(\.title)
        }
        #expect(titles() == ["Series", "Volume 2", "Volume 10"])
        #expect(titles("author") == ["Series"])
        #expect(titles(offline: true) == ["Volume 2", "Volume 10"])
        library.mark(remote, remote.chapters[0], read: true)
        options[.unread] = .include
        #expect(titles() == ["Volume 2", "Volume 10"])
        options.clearFilters()
        options.sort = .unread
        options.descending = true
        #expect(titles().last == "Series")
        library.mark(remote, remote.chapters[0], read: false)
        #expect(library.unread(remote) == 1)
    }

    @Test @MainActor func incognitoSavesNothing() {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(folder: root)
        library.incognito = true
        let chapter = Chapter.local(filename: "one", title: "Volume")
        let item = Listing(book: Book(filename: "one", title: "Volume", pages: 10), chapters: [chapter])
        library.record(item, chapter, page: 5, count: 10)
        #expect(library.history.isEmpty)
        #expect(library.position(item.book, chapter) == nil)
    }

    @Test func sourcePreferencesDecodeAndFilter() throws {
        let data = Data(#"[{"type":"list","key":"k","title":"Language","visible":true,"enabled":true,"entries":["French"],"entryValues":["fr"],"default":"fr"},{"type":"switch","visible":true,"enabled":false,"value":true}]"#.utf8)
        let rows = try JSONDecoder().decode([SourcePreference].self, from: data)
        #expect(rows.first?.current == .string("fr"))
        #expect(rows.last?.current == .bool(true))
        var source = Source.restored(id: 123, name: "Example")
        source.lang = "fr"
        let options = SourcePreferences(hiddenLanguages: ["fr"])
        #expect(!options.includes(source))
        source.lang = "en"
        #expect(options.includes(source))
    }

    @Test func themeRolesAreComplete() {
        #expect(Set(Theme.all.map(\.name)).count == Theme.all.count)
        for theme in Theme.all {
            #expect(theme.light.count == 16 && theme.dark.count == 16)
            #expect(theme.light[10] != theme.light[11])
            #expect(theme.dark[10] != theme.dark[11])
        }
    }

    @Test func trimOnlyBlankPageEdges() async throws {
        let context = try #require(CGContext(data: nil, width: 100, height: 200, bitsPerComponent: 8,
            bytesPerRow: 100, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        let blank = try #require(context.makeImage())
        let unchanged = await Artwork.shared.trimMargins(blank)
        #expect(unchanged.width == 100 && unchanged.height == 200)
        context.setFillColor(gray: 0.1, alpha: 1)
        context.fill(CGRect(x: 10, y: 25, width: 80, height: 155))
        let page = try #require(context.makeImage())
        let cropped = await Artwork.shared.trimMargins(page)
        #expect(cropped.width == 84 && cropped.height == 159)
    }
}

struct ReadingModeTests {
    /// The numbers are Android's: they travel in backups and sync.
    @Test(arguments: zip([1, 2, 3, 4, 5], [ReadingMode.leftToRight, .rightToLeft, .vertical, .strip, .continuous]))
    func sharesAndroidsNumbers(flags: Int, mode: ReadingMode) {
        #expect(mode.flags == Int64(flags))
        #expect(ReadingMode(flags: Int64(flags | 0x20)) == mode)
    }

    @Test func noModeIsTheDefault() { #expect(ReadingMode(flags: 0x20) == nil) }

    @Test func switchedOffTapsStayOff() throws {
        let name = "ReadingModeTests"
        let settings = try #require(UserDefaults(suiteName: name))
        defer { settings.removePersistentDomain(forName: name) }
        StoredReaderSettings.migrate(settings)
        #expect(settings.object(forKey: "reader.zones") == nil)
        settings.set(false, forKey: "reader.taps")
        StoredReaderSettings.migrate(settings)
        #expect(TapZones.names[settings.integer(forKey: "reader.zones")] == "Disabled")
        #expect(settings.object(forKey: "reader.taps") == nil)
    }
}

struct NoticeTests {
    @Test func licencesListEveryPart() throws {
        let groups = Notice.all()
        #expect(groups.map(\.group) == ["App", "Extension engine", "Java VM"])
        for notice in groups.flatMap(\.notices) {
            #expect(!notice.files.isEmpty, "\(notice.name)")
            for file in notice.files { #expect(try !String(contentsOf: file, encoding: .utf8).isEmpty) }
        }
    }

    @Test func licencesFlowOnANarrowScreen() {
        let text = """
          Permission is hereby granted, free of charge, to any person obtaining a copy
          of this software.
          - A list
          - keeps its lines
        """
        #expect(Notice.flowing(text) == """
        Permission is hereby granted, free of charge, to any person obtaining a copy of this software.
        - A list
        - keeps its lines
        """)
    }
}
