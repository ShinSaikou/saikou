import Foundation
import SaikouRuntime

// A comma separates alternatives. Keep IDs as exact 64-bit values, even when
// the query also contains text (for example a list copied from a restore report).
struct ExtensionSearch {
    private let terms: [String]
    private let ids: Set<String>
    var isEmpty: Bool { terms.isEmpty }

    init(_ query: String) {
        terms = query.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        ids = Set(terms.compactMap { Int64($0).map(String.init) })
    }

    private func contains(_ text: String) -> Bool {
        let lower = text.lowercased()
        return terms.contains { lower.contains($0) }
    }

    func matches(_ item: AvailableExtension) -> Bool {
        isEmpty || contains(item.name) || contains(item.pkgName) || item.sources.contains {
            ids.contains($0.id) || contains($0.name) || contains($0.homeUrl)
        }
    }

    func matches(_ item: InstalledExtension) -> Bool {
        isEmpty || contains(item.name) || contains(item.pkgName) || item.sources.contains {
            ids.contains($0.id) || contains($0.name) || contains($0.baseUrl ?? "")
        }
    }
}

extension AvailableExtension {
    var languages: [String] { sources.isEmpty ? [lang] : sources.map(\.lang) }
}

extension AvailableExtension {
    /// The page of its first source.
    var website: URL? { sources.first.flatMap { URL(website: $0.homeUrl) } }
}

enum ExtensionRow: Identifiable, Equatable {
    case installed(InstalledExtension), offer(AvailableExtension)

    var pkgName: String {
        switch self {
        case .installed(let item): item.pkgName
        case .offer(let offer): offer.pkgName
        }
    }
    var name: String {
        switch self {
        case .installed(let item): item.name
        case .offer(let offer): offer.name
        }
    }
    var id: String {
        switch self {
        case .installed: pkgName
        case .offer(let offer): offer.repoIndexUrl + " " + offer.pkgName
        }
    }
}

struct ExtensionGroup: Identifiable, Equatable {
    enum Kind: Equatable { case updates, installed, untrusted, errors, offers(String) }
    let kind: Kind
    let rows: [ExtensionRow]

    var title: String {
        switch kind {
        case .updates: "Updates pending"
        case .installed: "Installed"
        case .untrusted: "Needs trust"
        case .errors: "Did not load"
        case .offers(let language): languageName(language)
        }
    }
    var id: String {
        if case .offers(let language) = kind { return "offers-" + language }
        return title
    }
}

extension Catalog {
    /// Several languages first, then English, then by code.
    nonisolated static func languageOrder(_ a: String, _ b: String) -> Bool {
        func place(_ code: String) -> Int { ["all", "en"].firstIndex(of: code) ?? 2 }
        return (place(a), a) < (place(b), b)
    }

    /// What the Extensions page lists: first what needs a decision, then what is installed, then
    /// what can be, by language.
    func groups(for search: ExtensionSearch) -> [ExtensionGroup] {
        func byName(_ a: String, _ b: String) -> Bool { a.localizedCaseInsensitiveCompare(b) == .orderedAscending }
        let onDisk = Set(installed.map(\.pkgName))
        let found = installed.filter { !(preferences.hideAdult && $0.contentWarning == .nsfw) && search.matches($0) }
        let working = found.filter { $0.problem == nil && $0.isTrusted }
        let offers = available.filter { item in
            !onDisk.contains(item.pkgName) && !(preferences.hideAdult && item.contentWarning == .nsfw)
                // An extension for several languages names each of them on its sources.
                && item.languages.contains(where: preferences.includes(language:)) && search.matches(item)
        }
        let languages = Dictionary(grouping: offers, by: \.lang)
        var groups = [
            ExtensionGroup(kind: .updates, rows: working.filter(\.hasUpdate).map { .installed($0) }),
            // One that no repository offers any more goes first, so it is seen.
            ExtensionGroup(kind: .installed, rows: (working.filter { !$0.hasUpdate && $0.isObsolete }
                                                    + working.filter { !$0.hasUpdate && !$0.isObsolete }).map { .installed($0) }),
            ExtensionGroup(kind: .untrusted, rows: found.filter { $0.problem == nil && !$0.isTrusted }.map { .installed($0) }),
            ExtensionGroup(kind: .errors, rows: found.filter { $0.problem != nil }.map { .installed($0) }),
        ]
        for language in languages.keys.sorted(by: Self.languageOrder) {
            groups.append(ExtensionGroup(kind: .offers(language), rows: (languages[language] ?? []).sorted { byName($0.name, $1.name) }.map { .offer($0) }))
        }
        return groups.filter { !$0.rows.isEmpty }
    }
}
