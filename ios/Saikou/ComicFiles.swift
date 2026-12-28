import Foundation
import ImageIO
import PDFKit
import SaikouRuntime
import ZIPFoundation

enum ComicError: LocalizedError {
    case empty, unreadable, locked, tooLarge, unavailable, missingSource

    var errorDescription: String? {
        switch self {
        case .empty: "No readable pages were found."
        case .unreadable: "This page couldn’t be opened. Check the image or file format."
        case .locked: "This PDF needs a password. Import an unlocked copy."
        case .tooLarge: "This page is too large to open safely."
        case .unavailable: "The extension runtime isn’t ready. Check its status in More."
        case .missingSource: "Install and trust this title’s extension in Browse to use it again."
        }
    }
}

func message(_ error: Error) -> String {
    if let failure = error as? HostError {
        switch failure.code {
        case .sourceNotFound, .untrusted, .notInstalled: return ComicError.missingSource.localizedDescription
        case .cloudflare: return "This site requires verification. Open the source in Browse and tap the globe to finish the check."
        default: break
        }
    }
    return error.localizedDescription
}

/// Only the active comic is kept open. ZIP entry names never become filesystem paths.
actor ComicFiles {
    static let shared = ComicFiles()
    private let directory = URL.applicationSupportDirectory.appending(path: "Comics")
    private var current: (name: String, document: Document)?

    private enum Document {
        case pdf(PDFDocument)
        case zip(Archive, [Entry])

        var count: Int {
            switch self {
            case .pdf(let pdf): pdf.pageCount
            case .zip(_, let entries): entries.count
            }
        }
    }

    private func open(_ name: String) throws -> Document {
        if let current, current.name == name { return current.document }
        let url = directory.appending(path: name)
        let document: Document
        if url.pathExtension == "pdf" {
            guard let pdf = PDFDocument(url: url) else { throw ComicError.unreadable }
            if pdf.isLocked { throw ComicError.locked }
            document = .pdf(pdf)
        } else {
            let archive = try Archive(url: url, accessMode: .read)
            let formats = Set(["jpeg", "jpg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tiff"])
            var entries: [Entry] = []
            for entry in archive where entry.type == .file {
                let path = entry.path
                guard formats.contains((path as NSString).pathExtension.lowercased()) else { continue }
                let hidden = path.split(separator: "/").contains { $0 == "__MACOSX" || $0.hasPrefix(".") }
                if !hidden { entries.append(entry) }
            }
            entries.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            document = .zip(archive, entries)
        }
        guard document.count > 0 else { throw ComicError.empty }
        current = (name, document)
        return document
    }

    func importComic(_ url: URL) throws -> Listing {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let type = url.pathExtension.lowercased()
        guard ["zip", "cbz", "pdf"].contains(type) else { throw ComicError.unreadable }
        let name = UUID().uuidString + "." + type
        let title = url.deletingPathExtension().lastPathComponent
        let destination = directory.appending(path: name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            let count = try open(name).count
            let book = Book(filename: name, title: title, pages: count)
            return Listing(book: book, chapters: [.local(filename: name, title: title)], added: .now)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    func delete(_ book: Book) throws {
        guard case .file(let name, _, _) = book.origin else { return }
        if current?.name == name { current = nil }
        let url = directory.appending(path: name)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func page(_ name: String, at index: Int, pixels: Int) throws -> CGImage {
        try Task.checkCancellation()
        switch try open(name) {
        case .pdf(let document):
            guard let page = document.page(at: index) else { throw ComicError.unreadable }
            let size = page.bounds(for: .cropBox).size
            let side = max(size.width, size.height)
            guard side > 0, side.isFinite else { throw ComicError.unreadable }
            let scale = CGFloat(pixels) / side
            let target = CGSize(width: size.width * scale, height: size.height * scale)
            guard let image = page.thumbnail(of: target, for: .cropBox).cgImage else { throw ComicError.unreadable }
            return image
        case .zip(let file, let entries):
            guard entries.indices.contains(index) else { throw ComicError.unreadable }
            let entry = entries[index]
            let limit = 64 * 1024 * 1024
            guard entry.uncompressedSize <= limit else { throw ComicError.tooLarge }
            var data = Data()
            let crc = try file.extract(entry) { chunk in
                try Task.checkCancellation()
                guard chunk.count <= limit - data.count else { throw ComicError.tooLarge }
                data.append(chunk)
            }
            guard crc == entry.checksum else { throw ComicError.unreadable }
            return try decodeImage(data, pixels: pixels)
        }
    }
}

func decodeImage(_ data: Data, pixels: Int) throws -> CGImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ComicError.unreadable }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        throw ComicError.unreadable
    }
    return image
}

/// The size an image file states, turned the way it's meant to be seen.
func imageSize(_ source: CGImageSource) -> CGSize? {
    guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0 else { return nil }
    let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4
    return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
}

/// A page to read. Its longer side is limited, except on a long strip, which would lose its width to
/// that: there the whole picture is, to 16 million pixels.
func decodePage(_ data: Data) throws -> CGImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let size = imageSize(source) else {
        throw ComicError.unreadable
    }
    guard size.height > size.width * 3 else { return try decodeImage(data, pixels: 4096) }
    let scale = min(1, 2048 / size.width, (16_000_000 / (size.width * size.height)).squareRoot())
    return try decodeImage(data, pixels: Int(size.height * scale))
}
