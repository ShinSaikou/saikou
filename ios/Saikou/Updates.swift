import SaikouRuntime
import SwiftUI

enum UpdateRule: String, CaseIterable, Codable {
    case any = "Any", include = "Include", exclude = "Exclude"
    func matches(_ value: Bool) -> Bool { self == .any || (self == .include) == value }
}

struct UpdateFilters: View {
    @Binding var unread: UpdateRule
    @Binding var started: UpdateRule
    @Binding var downloaded: UpdateRule
    @Binding var bookmarked: UpdateRule
    @Binding var category: String
    @Environment(Library.self) private var library
    @State private var tab = 0

    var body: some View {
        OptionsSheet(tabs: library.shelves.isEmpty ? ["Filter"] : ["Filter", "Categories"], tab: $tab) {
            if tab == 0 {
                SheetRow.rule("Downloaded", $downloaded)
                SheetRow.rule("Unread", $unread)
                SheetRow.rule("Started", $started)
                SheetRow.rule("Bookmarked", $bookmarked)
            } else {
                SheetRow.radio("All", category.isEmpty) { category = "" }
                ForEach(library.shelves) { shelf in SheetRow.radio(shelf.name, category == shelf.key) { category = shelf.key } }
            }
        }
    }
}

extension Listing {
    // Android's Updates view requires a recent upload fetched after the title
    // joined the library. Recover that history on imports and older iOS restores.
    mutating func recoverUpdates(now: Date = .now) {
        guard let added, let metadata = android,
              let since = Calendar.current.date(byAdding: .month, value: -3, to: now)?.millis else { return }
        let joined = added.millis
        let latest = now.millis
        for chapter in chapters where chapter.dateUpload > since && updates[chapter.url] == nil {
            if let fetched = metadata.chapters[chapter.url]?.dateFetch, fetched > joined, fetched <= latest {
                updates[chapter.url] = Date(millis: fetched)
            }
        }
    }
}
