import SwiftUI

enum ShelfLayout: String, CaseIterable, Codable {
    case compact = "Compact grid", comfortable = "Comfortable grid", covers = "Cover-only grid", list = "List"
    /// The stored name of `covers` is older than its title.
    var title: String { self == .covers ? "Cover only grid" : rawValue }
}

enum ShelfSort: String, CaseIterable, Codable {
    case title = "Alphabetically", read = "Last read", updated = "Last entry update", unread = "Unread count"
    case count = "Total chapters", latest = "Latest chapter", fetched = "Date fetched", added = "Date added"
    case random = "Random"
}

enum ShelfFilter: String, CaseIterable, Codable, CodingKeyRepresentable {
    case downloaded = "Downloaded", unread = "Unread", started = "Started", bookmarked = "Bookmarked"
    case completed = "Completed", interval = "Custom update interval", tracked = "Tracked"

    /// The interval's filter comes and goes with its switch.
    static var offered: [Self] { allCases.filter { $0 != .interval || UserDefaults.standard.bool(forKey: Experiments.interval) } }
}

struct LibraryDisplay: Codable, Equatable, SettingGroup {
    static let key = "library.display"

    var layout = ShelfLayout.compact
    var columns = 0
    var sort = ShelfSort.title
    var descending = false
    /// What Random orders by; another number gives another order.
    var seed = 0
    var rules: [ShelfFilter: UpdateRule] = [:]
    var showUnread = true
    var showDownloads = false
    var showLocal = true
    var showLanguage = false
    var showContinue = false
    var showCategories = true
    var showCounts = false

    init(layout: ShelfLayout = .compact, sort: ShelfSort = .title, descending: Bool = false) {
        self.layout = layout
        self.sort = sort
        self.descending = descending
    }

    /// Reads what is there: an earlier version stored fewer settings, and its filters were on or off.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decode(T.self, forKey: key)) ?? fallback }
        layout = value(.layout, layout)
        columns = value(.columns, columns)
        sort = value(.sort, sort)
        descending = value(.descending, descending)
        seed = value(.seed, seed)
        rules = value(.rules, rules)
        showUnread = value(.showUnread, showUnread)
        showDownloads = value(.showDownloads, showDownloads)
        showLocal = value(.showLocal, showLocal)
        showLanguage = value(.showLanguage, showLanguage)
        showContinue = value(.showContinue, showContinue)
        showCategories = value(.showCategories, showCategories)
        showCounts = value(.showCounts, showCounts)
        let old = try decoder.container(keyedBy: OldFilter.self)
        for (key, filter) in [(OldFilter.unread, ShelfFilter.unread), (.offline, .downloaded), (.tracked, .tracked)]
        where (try? old.decode(Bool.self, forKey: key)) == true { rules[filter] = .include }
    }

    private enum OldFilter: String, CodingKey { case unread, offline, tracked }

    subscript(filter: ShelfFilter) -> UpdateRule {
        get { rules[filter] ?? .any }
        set { rules[filter] = newValue == .any ? nil : newValue }
    }

    private var active: [ShelfFilter: UpdateRule] { rules.filter { ShelfFilter.offered.contains($0.key) } }
    var filtered: Bool { !active.isEmpty }

    mutating func clearFilters() { rules = [:] }

    /// Another key keeps the direction, the same one turns it round. Random is shuffled anew.
    mutating func sort(by key: ShelfSort) {
        if key == .random { seed = .random(in: 1...Int(Int32.max)) }
        else if key == sort { descending.toggle() }
        sort = key
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        if let data = defaults.data(forKey: key),
           let value = try? JSONDecoder().decode(Self.self, from: data) { return value }
        if defaults.object(forKey: "libraryByName") != nil && !defaults.bool(forKey: "libraryByName") {
            return Self(sort: .added, descending: true)
        }
        return Self()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    @MainActor private func includes(_ item: Listing, _ filter: ShelfFilter, library: Library, downloads: Downloads) -> Bool {
        switch filter {
        case .downloaded: item.book.isLocal || downloads.counts[item.id, default: 0] > 0
        case .unread: library.unread(item) > 0
        case .started: library.started(item)
        case .bookmarked: item.android?.chapters.values.contains(where: \.bookmark) == true
        case .completed: if case .online(_, let manga) = item.book.origin { manga.status == 2 } else { false }
        case .interval: item.rhythm?.chosen == true
        case .tracked: item.tracks?.isEmpty == false
        }
    }

    @MainActor private func rank(_ item: Listing, library: Library) -> Double {
        switch sort {
        case .title: 0
        case .read: library.lastRead(item)?.timeIntervalSince1970 ?? 0
        case .updated, .fetched: Double(item.fetched)
        case .unread: Double(library.unread(item))
        case .count: Double(item.chapters.count)
        case .latest: Double(item.chapters.map(\.dateUpload).max() ?? 0)
        case .added: item.added?.timeIntervalSince1970 ?? 0
        case .random:
            // The same on every launch, unlike `hashValue`.
            Double(item.id.utf8.reduce(UInt64(bitPattern: Int64(seed)) &+ 0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 } >> 12)
        }
    }

    @MainActor
    func books(_ items: [Listing], library: Library, downloads: Downloads, search: String, downloadedOnly: Bool) -> [Book] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var rules = active
        if downloadedOnly { rules[.downloaded] = .include }
        let selected = items.filter { item in
            guard rules.allSatisfy({ $1.matches(includes(item, $0, library: library, downloads: downloads)) }) else { return false }
            if query.isEmpty || item.book.title.localizedCaseInsensitiveContains(query) { return true }
            guard case .online(let source, let manga) = item.book.origin else { return false }
            return [manga.author, manga.artist, manga.genre, source.name].contains { $0?.localizedCaseInsensitiveContains(query) == true }
        }
        // Compute chapter-based sort keys once per title, not on every comparison.
        return selected.map { ($0.book, rank($0, library: library)) }.sorted { a, b in
            if a.1 != b.1 { return descending ? a.1 > b.1 : a.1 < b.1 }
            let order = a.0.title.localizedStandardCompare(b.0.title)
            if order == .orderedSame { return a.0.id < b.0.id }
            return order == (sort == .title && descending ? .orderedDescending : .orderedAscending)
        }.map(\.0)
    }
}

extension Listing {
    /// When the newest of its chapters was found, in milliseconds.
    var fetched: Int64 {
        max(updates.values.max()?.millis ?? 0, android?.chapters.values.map(\.dateFetch).max() ?? 0)
    }
}

struct TabStrip: View {
    let labels: [String]
    @Binding var index: Int
    var scrollable = false
    /// A number behind each label.
    var counts: [Int]?
    /// The parent category's name over a subcategory's.
    var parents: [String?] = []
    @Environment(\.palette) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var underline

    var body: some View {
        Group {
            if scrollable {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        tabs
                    }
                    .onAppear { reader.scrollTo(index, anchor: .center) }
                    .onChange(of: index) { _, value in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { reader.scrollTo(value, anchor: .center) }
                    }
                }
            } else { tabs }
        }
        .background(alignment: .bottom) { colors.outline.frame(height: 0.6) }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { i in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { index = i }
                } label: {
                    VStack(spacing: 1) {
                        if parents.indices.contains(i), let parent = parents[i] {
                            Text(parent).font(.caption2.weight(.medium)).foregroundStyle(colors.muted)
                        }
                        HStack(spacing: 6) {
                            Text(labels[i]).font(.subheadline.weight(.medium))
                                .foregroundStyle(index == i ? colors.accent : colors.ink)
                            if let counts, counts.indices.contains(i) {
                                Text("\(counts[i])").font(.caption2.weight(.medium)).foregroundStyle(colors.muted)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(colors.raised, in: Capsule())
                            }
                        }
                    }.lineLimit(1)
                        .frame(minHeight: parents.contains { $0 != nil } ? 60 : 46)
                        .overlay(alignment: .bottom) {
                            if index == i {
                                Capsule().fill(colors.accent).frame(height: 3).matchedGeometryEffect(id: "line", in: underline)
                            }
                        }
                        .padding(.horizontal, scrollable ? 16 : 6)
                        .frame(maxWidth: scrollable ? nil : .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel(labels[i])
                .accessibilityValue(counts.flatMap { $0.indices.contains(i) ? "\($0[i]) titles" : nil } ?? "")
                .accessibilityAddTraits(index == i ? .isSelected : [])
                .id(i)
            }
        }
    }
}

struct LibrarySettings: View {
    @Binding var options: LibraryDisplay
    @AppStorage("downloadedOnly") private var downloadedOnly = false
    @State private var section = 0

    var body: some View {
        OptionsSheet(tabs: ["Filter", "Sort", "Display"], tab: $section) {
            switch section {
            case 0:
                ForEach(ShelfFilter.offered, id: \.self) { filter in
                    SheetRow.rule(filter.rawValue, $options[filter], forced: filter == .downloaded && downloadedOnly)
                }
            case 1:
                ForEach(ShelfSort.allCases, id: \.self) { key in
                    if key == .random {
                        SheetRow(title: key.rawValue, symbol: options.sort == key ? .refresh : nil, active: true) { options.sort(by: key) }
                            .accessibilityAddTraits(options.sort == key ? .isSelected : [])
                    } else {
                        SheetRow.sort(key.rawValue, descending: options.sort == key ? options.descending : nil) { options.sort(by: key) }
                    }
                }
            default:
                ForEach(ShelfLayout.allCases, id: \.self) { layout in
                    SheetRow.radio(layout.title, layout == options.layout) { options.layout = layout }
                }
                if options.layout != .list {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Columns")
                            Text(options.columns == 0 ? "Auto" : "\(options.columns)").font(.caption)
                        }.font(.subheadline.weight(.medium)).frame(minWidth: 72, alignment: .leading).accessibilityHidden(true)
                        Slider(value: Binding(get: { Double(options.columns) }, set: { options.columns = Int($0) }), in: 0...10, step: 1)
                            .accessibilityLabel("Columns").accessibilityValue(options.columns == 0 ? "Auto" : "\(options.columns)")
                    }.padding(.horizontal, 24).padding(.vertical, 6)
                }
                SheetRow.check("Unread badge", $options.showUnread)
                SheetRow.check("Downloaded badge", $options.showDownloads)
                SheetRow.check("Local badge", $options.showLocal)
                SheetRow.check("Language badge", $options.showLanguage)
                SheetRow.check("Category tabs", $options.showCategories)
                SheetRow.check("Entry count", $options.showCounts)
                SheetRow.check("Continue reading button", $options.showContinue)
            }
        }
    }
}
