import Foundation
import SaikouRuntime
import Testing
import UIKit
@testable import Saikou

/// Puts an offline series into the app's own library on a test simulator, for the reader's UI tests.
/// Each page draws its number in black and white columns, so a test can tell from a screenshot which
/// page is on screen instead of trusting the page counter. Every UI test reads a chapter of its own.
/// See `ReaderTests` in SaikouUITests.
struct ReaderSeed {
    static let title = "Reader Test Series"
    static let chapters = 16
    static let pages = 8

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAIKOU_SEED_READER"] == "1"))
    @MainActor func seed() throws {
        let book = Book(source: .restored(id: 1, name: "Test"), manga: Manga(url: "/reader", title: Self.title))
        let chapters = (1...Self.chapters).reversed().map {
            Chapter(url: "/reader/\($0)", name: String(format: "Chapter %02d", $0), chapterNumber: Double($0))
        }
        var library = URL.applicationSupportDirectory.appending(path: "Library-v1")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: library.appending(path: "read-\(book.id).json"))
        let item = Listing(book: book, chapters: chapters, added: .now, checked: .now)
        try JSONEncoder().encode(item).write(to: library.appending(path: "\(book.id).json"))
        library = Artwork.downloads
        for chapter in chapters {
            let folder = library.appending(path: Artwork.key(book, chapter))
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for page in 0..<Self.pages {
                try draw(chapter: Int(chapter.chapterNumber), page: page).write(to: folder.appending(path: "\(page)"))
            }
            try JSONEncoder().encode(Self.pages).write(to: folder.appending(path: "count"))
        }
    }

    /// The same pages as files the reader opens itself: a comic archive and a PDF.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SAIKOU_SEED_READER"] == "1"))
    @MainActor func seedFiles() async throws {
        let library = Library()
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let images = folder.appending(path: "Reader Test Comic")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        for page in 0..<Self.pages { try draw(chapter: 17, page: page).write(to: images.appending(path: "\(page).png")) }
        let comic = folder.appending(path: "Reader Test Comic.cbz")
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: images, options: .forUploading, error: &failure) { zip in
            try? FileManager.default.copyItem(at: zip, to: comic)
        }
        #expect(failure == nil)

        let pdf = folder.appending(path: "Reader Test PDF.pdf")
        let sheet = CGRect(x: 0, y: 0, width: 1000, height: 1500)
        let pages = try (0..<Self.pages).map { try #require(UIImage(data: draw(chapter: 18, page: $0))) }
        try UIGraphicsPDFRenderer(bounds: sheet).writePDF(to: pdf) { context in
            for page in pages {
                context.beginPage()
                page.draw(in: sheet)
            }
        }

        for file in [comic, pdf] {
            let title = file.deletingPathExtension().lastPathComponent
            for old in library.listings.values where old.book.title == title { await library.deleteImport(old) }
            await library.importComic(file)
            #expect(library.error == nil)
            #expect(library.listings.values.contains { $0.book.title == title })
        }
    }

    private func draw(chapter: Int, page: Int) throws -> Data {
        let size = CGSize(width: 1000, height: 1500)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let code = chapter * 32 + page
        return try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            for bit in 0..<10 {
                (code & (512 >> bit) == 0 ? UIColor.black : .white).setFill()
                context.fill(CGRect(x: CGFloat(bit) * 100, y: 0, width: 100, height: size.height))
            }
            UIColor(hue: CGFloat(page) / CGFloat(Self.pages), saturation: 0.25, brightness: 0.95, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 100, width: size.width, height: 200))
            ("C\(chapter)  P\(page + 1)" as NSString).draw(at: CGPoint(x: 160, y: 90), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 170), .foregroundColor: UIColor.black])
        }.pngData())
    }
}
