import Foundation
import ImageIO
import SaikouRuntime
import UIKit
import UniformTypeIdentifiers

enum ChapterContent: Sendable {
    case file(String, Int)
    case downloaded(URL, Int)
    case online(ExtensionHost, String, [Page])

    var count: Int {
        switch self {
        case .file(_, let n), .downloaded(_, let n): n
        case .online(_, _, let pages): pages.count
        }
    }

    static func load(_ book: Book, chapter: Chapter, host: ExtensionHost?) async throws -> Self {
        switch book.origin {
        case .file(let name, _, let count): return .file(name, count)
        case .online(let source, _):
            if let stored = await Artwork.shared.downloaded(book, chapter) { return stored }
            guard let host else { throw ComicError.unavailable }
            let pages = try await host.pages(ChapterParams(sourceId: source.id, chapter: chapter))
            guard !pages.isEmpty else { throw ComicError.empty }
            return .online(host, source.id, pages)
        }
    }
}

/// Decode outside the UI thread, retain only a few full pages, and consume the host's temporary
/// files immediately. Persistent downloads live separately from the discardable covers and from the
/// pages read online, which stay on disk so turning back to one doesn't fetch it again.
actor Artwork {
    static let shared = Artwork()
    private let images = NSCache<NSString, CGImage>()
    private let covers = URL.cachesDirectory.appending(path: "Covers")
    private let read = URL.cachesDirectory.appending(path: "Pages")
    private static let chosen = URL.applicationSupportDirectory.appending(path: "Covers")
    static let downloads = URL.applicationSupportDirectory.appending(path: "Downloads")
    private let files = FileManager.default

    init() { images.totalCostLimit = 72 * 1024 * 1024 }

    private func cache(_ image: CGImage, key: String) -> CGImage {
        images.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    private func consume(_ image: ImageFile, host: ExtensionHost) throws -> Data {
        let url = URL(filePath: image.path).resolvingSymlinksInPath()
        let root = host.configuration.cacheDir.appending(path: "images").resolvingSymlinksInPath()
        guard url.deletingLastPathComponent().path == root.path else { throw ComicError.unreadable }
        defer { try? files.removeItem(at: url) }
        try Task.checkCancellation()
        guard image.size <= 64 * 1024 * 1024 else { throw ComicError.tooLarge }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    func cover(_ book: Book, host: ExtensionHost?) async throws -> CGImage {
        let key = "cover-" + book.id
        if let image = images.object(forKey: key as NSString) { return image }
        if let data = try? Data(contentsOf: chosen(book)), let image = try? decodeImage(data, pixels: 560) { return cache(image, key: key) }
        switch book.origin {
        case .file(let name, _, _):
            return cache(try await ComicFiles.shared.page(name, at: 0, pixels: 560), key: key)
        case .online(let source, let manga):
            guard let url = manga.thumbnailUrl, !url.isEmpty else { throw ComicError.unreadable }
            let destination = covers.appending(path: fileKey(source.id + "\n" + url))
            if let data = try? Data(contentsOf: destination), let image = try? decodeImage(data, pixels: 560) {
                return cache(image, key: key)
            }
            guard let host else { throw ComicError.unavailable }
            try Task.checkCancellation()
            let file = try await host.fetchCover(sourceId: source.id, url: url)
            let data = try consume(file, host: host)
            let image = try decodeImage(data, pixels: 560)
            try? files.createDirectory(at: covers, withIntermediateDirectories: true)
            try? data.write(to: destination, options: .atomic)
            return cache(image, key: key)
        }
    }

    /// A copy of the cover as the source sent it, or as it was chosen, under the title's name.
    func coverFile(_ book: Book, host: ExtensionHost?) async throws -> URL {
        let image = try await cover(book, host: host)
        var data = try? Data(contentsOf: chosen(book))
        if data == nil, case .online(let source, let manga) = book.origin, let url = manga.thumbnailUrl {
            data = try? Data(contentsOf: covers.appending(path: fileKey(source.id + "\n" + url)))
        }
        return try share(data, or: image, name: book.title)
    }

    /// A page as a file of its own.
    func pageFile(_ content: ChapterContent, key: String, index: Int, name: String) async throws -> URL {
        if case .file = content { return try share(nil, or: try await page(content, key: key, index: index), name: name) }
        let data = try await bytes(content, key: key, index: index)
        return try share(data, or: try await page(content, key: key, index: index), name: name)
    }

    private func share(_ data: Data?, or image: CGImage, name: String) throws -> URL {
        let type = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap(CGImageSourceGetType)
            .flatMap { UTType($0 as String)?.preferredFilenameExtension }
        let name = String(name.map { "/\\:?%*|\"<>".contains($0) ? "_" : $0 }.prefix(120))
        let folder = files.temporaryDirectory.appending(path: "Shared")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name + "." + (type ?? "png"))
        if let data, type != nil { try data.write(to: file, options: .atomic) }
        else {
            guard let png = UIImage(cgImage: image).pngData() else { throw ComicError.unreadable }
            try png.write(to: file, options: .atomic)
        }
        return file
    }

    /// Where a cover chosen for a title is kept.
    private func chosen(_ book: Book) -> URL { Self.chosen.appending(path: fileKey(book.id)) }

    func hasChosenCover(_ book: Book) -> Bool { files.fileExists(atPath: chosen(book).path) }
    func chosenCover(_ book: Book) -> Data? { try? Data(contentsOf: chosen(book)) }

    /// Shows the picture in `data` as the title's cover from now on; nil goes back to the source's.
    func chooseCover(_ data: Data?, for book: Book) throws {
        if let data {
            _ = try decodeImage(data, pixels: 560)
            try files.createDirectory(at: Self.chosen, withIntermediateDirectories: true)
            try data.write(to: chosen(book), options: .atomic)
        } else if hasChosenCover(book) { try files.removeItem(at: chosen(book)) }
        images.removeObject(forKey: "cover-" + book.id as NSString)
    }

    func page(_ content: ChapterContent, key: String, index: Int) async throws -> CGImage {
        let cacheKey = "\(key)/\(index)"
        if let image = images.object(forKey: cacheKey as NSString) { return image }
        try Task.checkCancellation()
        if case .file(let name, _) = content {
            return cache(try await ComicFiles.shared.page(name, at: index, pixels: 3200), key: cacheKey)
        }
        let data = try await bytes(content, key: key, index: index)
        do { return cache(try decodePage(data), key: cacheKey) }
        catch {
            // Don't keep a damaged copy, so that trying again fetches the page anew.
            if case .online = content { try? files.removeItem(at: read.appending(path: cacheKey)) }
            throw error
        }
    }

    /// Makes sure a page is on disk, and says how large it is when its file tells.
    func fetch(_ content: ChapterContent, key: String, index: Int) async throws -> CGSize? {
        if case .file = content { return nil }
        guard let source = CGImageSourceCreateWithData(try await bytes(content, key: key, index: index) as CFData, nil) else { return nil }
        return imageSize(source)
    }

    private func bytes(_ content: ChapterContent, key: String, index: Int) async throws -> Data {
        switch content {
        case .file: throw ComicError.unreadable
        case .downloaded(let directory, _):
            return try Data(contentsOf: directory.appending(path: "\(index)"), options: .mappedIfSafe)
        case .online(let host, let id, let pages):
            let folder = read.appending(path: key)
            let stored = folder.appending(path: "\(index)")
            if let data = try? Data(contentsOf: stored, options: .mappedIfSafe) { return data }
            let file = try await host.fetchImage(PageParams(sourceId: id, page: pages[index]))
            let data = try consume(file, host: host)
            try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: stored, options: .atomic)
            return data
        }
    }

    /// Keeps the chapters read last, up to `limit` bytes of pages.
    func trimPages(to limit: Int = 400 * 1024 * 1024) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let folders = (try? files.contentsOfDirectory(at: read, includingPropertiesForKeys: keys)) ?? []
        var total = 0
        let dated = folders.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (folder, _) in dated.sorted(by: { $0.1 > $1.1 }) {
            let pages = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
            total += pages.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            if total > limit { try? files.removeItem(at: folder) }
        }
    }

    nonisolated static func key(_ book: Book, _ chapter: Chapter) -> String {
        book.id + "-" + fileKey(chapter.url)
    }

    func downloaded(_ book: Book, _ chapter: Chapter) -> ChapterContent? {
        let folder = Self.downloads.appending(path: Self.key(book, chapter))
        guard let data = try? Data(contentsOf: folder.appending(path: "count")),
              let count = try? JSONDecoder().decode(Int.self, from: data), count > 0 else { return nil }
        return .downloaded(folder, count)
    }

    static var freeSpace: Int64? {
        (try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    func download(_ book: Book, _ chapter: Chapter, host: ExtensionHost, atOnce limit: Int = 1,
                  progress: @MainActor @Sendable (_ done: Int, _ count: Int) -> Void) async throws {
        guard case .online(let source, _) = book.origin else { return }
        let pages = try await host.pages(ChapterParams(sourceId: source.id, chapter: chapter))
        guard !pages.isEmpty else { throw ComicError.empty }
        let staging = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in pages.indices {
                // Pages come in as they are done, so any of them makes room for the next one.
                if index >= max(1, limit) {
                    try await group.next()
                    await progress(index - max(1, limit) + 1, pages.count)
                }
                group.addTask { try await self.save(PageParams(sourceId: source.id, page: pages[index]), to: staging.appending(path: "\(index)"), host: host) }
            }
            var done = max(0, pages.count - max(1, limit))
            while try await group.next() != nil {
                done += 1
                await progress(done, pages.count)
            }
        }
        try Task.checkCancellation()
        try JSONEncoder().encode(pages.count).write(to: staging.appending(path: "count"))
        var directory = Self.downloads
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try files.moveItem(at: staging, to: directory.appending(path: Self.key(book, chapter)))
    }

    /// A page that fails is asked for again, twice, after a pause.
    private func save(_ page: PageParams, to file: URL, host: ExtensionHost, tries: Int = 3) async throws {
        do {
            let data = try consume(try await host.fetchImage(page), host: host)
            guard CGImageSourceCreateWithData(data as CFData, nil) != nil else { throw ComicError.unreadable }
            try data.write(to: file)
        } catch let error as HostError where error.retryable && tries > 1 {
            try await Task.sleep(for: .seconds(tries == 3 ? 2 : 4))
            try await save(page, to: file, host: host, tries: tries - 1)
        }
    }

    func clearCaches() throws {
        for folder in [covers, read] where files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        images.removeAllObjects()
    }

    /// Makes a downloaded chapter another one's.
    func transferDownload(_ key: String, to new: String, move: Bool) throws {
        let (from, to) = (Self.downloads.appending(path: key), Self.downloads.appending(path: new))
        if move { try files.moveItem(at: from, to: to) } else { try files.copyItem(at: from, to: to) }
    }

    func removeDownload(_ key: String) throws {
        try files.removeItem(at: Self.downloads.appending(path: key))
    }
}


extension Artwork {
    /// `second` asks for the half of a split page that is read last.
    func apply(_ look: PageLook, second: Bool = false, to original: CGImage) -> (CGImage, PageMargins?) {
        var image = arrange(original, look.wide, second: second)
        if look.crop { image = trimMargins(image) }
        if look.gray || look.inverted { image = recolor(image, gray: look.gray, inverted: look.inverted) }
        return (image, look.margins ? margins(image) : nil)
    }

    private func arrange(_ image: CGImage, _ wide: WidePages, second: Bool) -> CGImage {
        let full = CGSize(width: image.width, height: image.height)
        guard wide != .whole, image.width > image.height else { return image }
        func half(left: Bool) -> CGImage? {
            image.cropping(to: CGRect(x: left ? 0 : image.width - image.width / 2, y: 0, width: image.width / 2, height: image.height))
        }
        if case .halves(let leftFirst) = wide { return half(left: leftFirst != second) ?? image }

        let size = wide.size(of: full)
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        // Up is where y grows.
        if case .turned(let left) = wide {
            context.translateBy(x: left ? size.width : 0, y: left ? 0 : size.height)
            context.rotate(by: left ? .pi / 2 : -.pi / 2)
            context.draw(image, in: CGRect(origin: .zero, size: full))
        } else if case .stacked(let leftFirst) = wide, let upper = half(left: leftFirst), let lower = half(left: !leftFirst) {
            context.draw(upper, in: CGRect(x: 0, y: full.height, width: size.width, height: full.height))
            context.draw(lower, in: CGRect(x: 0, y: 0, width: size.width, height: full.height))
        }
        return context.makeImage() ?? image
    }

    private func recolor(_ image: CGImage, gray: Bool, inverted: Bool) -> CGImage {
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(area)
        context.draw(image, in: area)
        if gray {
            context.setBlendMode(.saturation)
            context.fill(area)
        }
        if inverted {
            context.setBlendMode(.difference)
            context.fill(area)
        }
        return context.makeImage() ?? image
    }

    private func margins(_ image: CGImage) -> PageMargins? {
        let (w, h) = (24, 36)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        func dark(_ rows: Range<Int>) -> Bool {
            rows.reduce(0) { $0 + Int(pixels[$1 * w]) + Int(pixels[$1 * w + w - 1]) } < rows.count * 2 * 128
        }
        return PageMargins(top: dark(0..<h / 2), bottom: dark(h / 2..<h))
    }

    // Sample a thumbnail so toggling crop on long chapters doesn't allocate a second full-size page.
    func trimMargins(_ image: CGImage) -> CGImage {
        let w = min(300, image.width)
        let h = min(500, image.height)
        guard w > 8, h > 8, let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { return image }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let corners = [pixels[0], pixels[w-1], pixels[(h-1)*w], pixels[h*w-1]]
        let white = corners.allSatisfy { $0 >= 245 }
        guard white || corners.allSatisfy({ $0 < 10 }) else { return image }
        var left = w, right = 0, top = h, bottom = 0
        for y in 0..<h {
            for x in 0..<w {
                let value = pixels[y*w+x]
                if white ? value < 238 : value > 17 {
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                }
            }
        }
        guard right - left > w / 3, bottom - top > h / 3 else { return image }
        left = max(0, left - 2)
        top = max(0, top - 2)
        right = min(w, right + 3)
        bottom = min(h, bottom + 3)
        let rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            .applying(CGAffineTransform(scaleX: CGFloat(image.width) / CGFloat(w), y: CGFloat(image.height) / CGFloat(h)))
        return image.cropping(to: rect.integral) ?? image
    }
}
