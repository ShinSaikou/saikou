import SaikouRuntime
import SwiftUI

/// Icons of extensions: a file for an installed one, an address of its repository for the others.
actor IconStore {
    static let shared = IconStore()
    private let images = NSCache<NSString, UIImage>()
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 24 * 1024 * 1024,
                                   directory: URL.cachesDirectory.appending(path: "Icons"))
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        images.countLimit = 400
    }

    func image(_ address: String) async -> UIImage? {
        if let image = images.object(forKey: address as NSString) { return image }
        var data: Data?
        if address.hasPrefix("/") { data = try? Data(contentsOf: URL(filePath: address)) }
        else if let url = URL(string: address), url.scheme == "https",
                let (body, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 { data = body }
        guard let data, let image = UIImage(data: data), let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 144, height: 144)) else { return nil }
        images.setObject(small, forKey: address as NSString)
        return small
    }
}

struct ExtensionIcon: View {
    let address: String?
    var size: CGFloat = 40
    @State private var image: UIImage?
    @Environment(\.palette) private var colors

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else {
                RoundedRectangle(cornerRadius: 6).fill(colors.raised)
                    .overlay { Image(.puzzle).foregroundStyle(colors.muted.opacity(0.6)) }
            }
        }
        .frame(width: size, height: size).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
        .task(id: address) { image = if let address { await IconStore.shared.image(address) } else { nil } }
    }
}

struct SourceIcon: View {
    let source: Source
    @Environment(Catalog.self) private var catalog
    @Environment(\.palette) private var colors

    var body: some View {
        if source.id == Source.local.id {
            Image(.folder).icon(32).foregroundStyle(colors.ink).frame(width: 40, height: 40).accessibilityHidden(true)
        } else { ExtensionIcon(address: catalog.icons[source.pkgName]) }
    }
}

extension Source {
    /// The comics imported from Files, as one more source.
    static let local: Source = {
        var source = Source.restored(id: 0, name: "Local source")
        source.lang = "other"
        source.supportsLatest = true
        return source
    }()

    var website: URL? { baseUrl.flatMap(URL.init(website:)) }
}
