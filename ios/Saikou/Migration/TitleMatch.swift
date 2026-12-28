import Foundation

/// Finds a title among the results of a source's search, by the rules of the Android app.
struct TitleMatch {
    let title: String
    var keywords = ""
    /// Searches for the title's words too, and compares nothing but words.
    var deep = false

    /// How much alike two titles have to be, from 0 to 1.
    static let least = 0.4

    /// What to search for.
    var queries: [String] {
        guard deep else { return [add(keywords, to: title)] }
        let clean = Self.words(title)
        let words = clean.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        // A stable sort: of two words as long as each other the first stays first.
        let longest = words.enumerated().sorted { ($1.element.utf16.count, $0.offset) < ($0.element.utf16.count, $1.offset) }.map(\.element)
        let all = [[clean], Array(longest.prefix(2)), Array(longest.prefix(1)), Array(words.prefix(2)), Array(words.prefix(1))]
            .map { $0.joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        var seen = Set<String>()
        return all.filter { seen.insert($0).inserted }.map { add(keywords, to: $0) }
    }

    private func add(_ keywords: String, to query: String) -> String {
        let extra = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        return extra.isEmpty ? query : query + " " + extra
    }

    /// The result whose title is most like this one, if any is enough like it.
    func best(_ books: [Book]) -> Book? {
        let form = deep ? Self.words : Self.plain
        let own = form(title)
        return books.map { ($0, Self.similarity(own, form($0.sourceTitle))) }.filter { $0.1 >= Self.least }.max { $0.1 < $1.1 }?.0
    }

    // MARK: Forms

    /// Lowercase, without what is in brackets.
    static func plain(_ title: String) -> String {
        let lower = title.lowercased()
        let clean = squeeze(withoutBrackets(lower))
        return clean.isEmpty ? lower.trimmingCharacters(in: .whitespaces) : clean
    }

    /// Nothing but the words.
    static func words(_ title: String) -> String {
        var clean = withoutBrackets(title.lowercased())
        clean = clean.replacing(/(- часть|- глава) \d*/, with: " ").trimmingCharacters(in: .whitespaces)
        let latin = clean.replacing(/[^a-zA-Z0-9\- ]/, with: " ")
        // Of a title in another script nothing would be left.
        clean = latin.trimmingCharacters(in: .whitespaces).utf16.count <= 5 ? clean.replacing(/[^\p{L}0-9\- ]/, with: " ") : latin
        return squeeze(clean.trimmingCharacters(in: .whitespaces).replacing(" - ", with: " "))
    }

    private static func squeeze(_ text: String) -> String {
        text.replacing(/\ +/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func withoutBrackets(_ text: String) -> String {
        let clean = strip(text, opening: "([<{", closing: ")]}>")
        // A bracket that never closes takes the rest with it, so that is tried from the end.
        return clean.utf16.count > 5 ? clean : String(strip(String(text.reversed()), opening: ")]}>", closing: "([<{").reversed())
    }

    private static func strip(_ text: String, opening: String, closing: String) -> String {
        var depth = 0
        return text.filter { character in
            if opening.contains(character) { depth += 1; return false }
            if closing.contains(character) { depth = max(0, depth - 1); return false }
            return depth == 0
        }
    }

    /// 1 for the same text, 0 for one with nothing in common.
    static func similarity(_ first: String, _ second: String) -> Double {
        let (a, b) = (Array(first.utf16), Array(second.utf16))
        guard max(a.count, b.count) > 0 else { return 1 }
        var row = Array(0...b.count)
        for i in a.indices {
            var corner = row[0]
            row[0] = i + 1
            for j in b.indices {
                let cost = corner + (a[i] == b[j] ? 0 : 1)
                corner = row[j + 1]
                row[j + 1] = min(cost, row[j] + 1, corner + 1)
            }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }
}

extension Book {
    /// The name the source gives it.
    var sourceTitle: String {
        if case .online(_, let manga) = origin { return manga.title }
        return title
    }
}
