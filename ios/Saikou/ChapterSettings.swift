import SaikouRuntime
import SwiftUI

// Share the bit assignments in Android's Manga and ReadingMode. Change only the selected bits
// so e.g. Android's orientation and unsupported reader choices survive an edit on iOS.
struct ChapterDisplay: Equatable {
    enum Order: Int64, CaseIterable {
        case source = 0, number = 0x100, upload = 0x200, alphabet = 0x300
        var title: String {
            switch self {
            case .source: "Source order"
            case .number: "Chapter number"
            case .upload: "Upload date"
            case .alphabet: "Alphabetically"
            }
        }
    }

    var flags: Int64 = 0
    var excluded: Set<String> = []

    var ascending: Bool {
        get { flags & 1 != 0 }
        set { flags = (flags & ~1) | (newValue ? 1 : 0) }
    }
    var order: Order {
        get { Order(rawValue: flags & 0x300) ?? .source }
        set { flags = (flags & ~0x300) | newValue.rawValue }
    }
    var numbers: Bool {
        get { flags & 0x100000 != 0 }
        set { flags = (flags & ~0x100000) | (newValue ? 0x100000 : 0) }
    }
    var grouped: Bool {
        get { flags & 0x200000 != 0 }
        set { flags = (flags & ~0x200000) | (newValue ? 0x200000 : 0) }
    }
    enum Rule: Int64 {
        case unread = 2, downloaded = 8, bookmarked = 32
    }
    subscript(_ rule: Rule) -> UpdateRule {
        get {
            let bit = rule.rawValue
            return flags & bit != 0 ? .include : (flags & (bit << 1) != 0 ? .exclude : .any)
        }
        set {
            let bit = rule.rawValue
            flags = (flags & ~(bit * 3)) | (newValue == .include ? bit : (newValue == .exclude ? bit << 1 : 0))
        }
    }
    var filtered: Bool { flags & 0x7e != 0 || !excluded.isEmpty }

    func ordered(_ chapters: [Chapter]) -> [Chapter] {
        switch order {
        case .source: return ascending ? Array(chapters.reversed()) : chapters
        case .number: return chapters.sorted { ascending ? $0.chapterNumber < $1.chapterNumber : $0.chapterNumber > $1.chapterNumber }
        case .upload: return chapters.sorted { ascending ? $0.dateUpload < $1.dateUpload : $0.dateUpload > $1.dateUpload }
        case .alphabet:
            return chapters.sorted { $0.name.localizedStandardCompare($1.name) == (ascending ? .orderedAscending : .orderedDescending) }
        }
    }

    func title(_ chapter: Chapter) -> String {
        guard numbers, chapter.chapterNumber >= 0 else { return chapter.name }
        return "Chapter " + chapter.chapterNumber.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
    }
}

extension Listing {
    var chapterDisplay: ChapterDisplay {
        var result = ChapterDisplay()
        if case .int(let n) = android?.fields["chapterFlags"] { result.flags = n }
        result.excluded = excludedScanlators ?? []
        return result
    }
    var viewer: Int64 {
        if case .int(let value) = android?.fields["viewer"] { return value }
        return 0
    }
    var readingMode: ReadingMode? { ReadingMode(flags: viewer) }

    mutating func setDisplay(_ display: ChapterDisplay, clock: Int64) {
        excludedScanlators = display.excluded.isEmpty ? nil : display.excluded
        guard chapterDisplay.flags != display.flags else { return }
        var meta = android ?? AndroidMetadata()
        meta.fields["chapterFlags"] = .int(display.flags)
        meta.fields["displayModifiedAt"] = .int(clock)
        android = meta
    }

    mutating func setReadingMode(_ mode: ReadingMode?, clock: Int64) { setViewer(mode?.flags ?? 0, mask: 7, clock: clock) }

    /// Which way the screen may turn while this title is read; nil goes by the default.
    var rotation: Rotation? { Rotation(rawValue: Int(viewer & Rotation.mask)) }

    mutating func setRotation(_ rotation: Rotation?, clock: Int64) { setViewer(Int64(rotation?.rawValue ?? 0), mask: Rotation.mask, clock: clock) }

    private mutating func setViewer(_ bits: Int64, mask: Int64, clock: Int64) {
        guard viewer & mask != bits else { return }
        var meta = android ?? AndroidMetadata()
        meta.fields["viewer"] = .int((viewer & ~mask) | bits)
        meta.fields["displayModifiedAt"] = .int(clock)
        android = meta
    }

    @MainActor func modeBinding(_ library: Library) -> Binding<ReadingMode?> {
        Binding(get: { (library.listings[id] ?? self).readingMode }, set: { choice in
            var latest = library.listings[id] ?? self
            latest.setReadingMode(choice, clock: Date.now.millis)
            library.save(latest)
        })
    }

    @MainActor func rotationBinding(_ library: Library) -> Binding<Rotation?> {
        Binding(get: { (library.listings[id] ?? self).rotation }, set: { choice in
            var latest = library.listings[id] ?? self
            latest.setRotation(choice, clock: Date.now.millis)
            library.save(latest)
        })
    }
}

struct ChapterSettings: View {
    let item: Listing
    let offline: Bool
    @Environment(\.palette) private var colors
    @Environment(Library.self) private var library
    @State private var section = 0

    private var display: Binding<ChapterDisplay> {
        Binding(get: { (library.listings[item.id] ?? item).chapterDisplay }, set: { value in
            var latest = library.listings[item.id] ?? item
            latest.setDisplay(value, clock: Date.now.millis)
            library.save(latest)
        })
    }

    var body: some View {
        OptionsSheet(tabs: ["Filter", "Sort", "Display"], tab: $section) {
            switch section {
            case 0:
                SheetRow.rule("Downloaded", display[.downloaded], forced: offline)
                SheetRow.rule("Unread", display[.unread])
                SheetRow.rule("Bookmarked", display[.bookmarked])
                let groups = Set(item.chapters.compactMap(\.scanlator)).filter { !$0.isEmpty }.sorted()
                if groups.count > 1 || !display.wrappedValue.excluded.isEmpty {
                    SectionCaption("Scanlator groups").padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 4)
                    ForEach(groups, id: \.self) { group in
                        SheetRow.check(group, Binding(get: { !display.wrappedValue.excluded.contains(group) }, set: { visible in
                            if visible { display.wrappedValue.excluded.remove(group) }
                            else { display.wrappedValue.excluded.insert(group) }
                        }))
                    }
                }
            case 1:
                ForEach(ChapterDisplay.Order.allCases, id: \.self) { order in
                    SheetRow.sort(order.title, descending: display.wrappedValue.order == order ? !display.wrappedValue.ascending : nil) {
                        var changed = display.wrappedValue
                        changed.ascending = changed.order == order ? !changed.ascending : true
                        changed.order = order
                        display.wrappedValue = changed
                    }
                }
            default:
                SheetRow.radio("By chapter name", !display.wrappedValue.numbers) { display.wrappedValue.numbers = false }
                SheetRow.radio("By chapter number", display.wrappedValue.numbers) { display.wrappedValue.numbers = true }
                if item.android?.chapters.values.contains(where: { $0.volume != nil }) == true {
                    SheetRow.check("Group by volume", display.grouped)
                }
            }
            Button("Reset") {
                display.wrappedValue = ChapterDisplay(flags: display.wrappedValue.flags & ~0x30037f)
            }.font(.subheadline.weight(.medium)).foregroundStyle(colors.accent).frame(maxWidth: .infinity, minHeight: 48, alignment: .trailing)
            .padding(.horizontal, 24)
        }
    }
}
