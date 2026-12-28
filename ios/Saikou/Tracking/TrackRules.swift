import Foundation

/// A day as the Android app stores it: its midnight on this device, in milliseconds. 0 is no day.
enum TrackDay {
    private static var calendar: Calendar { Calendar(identifier: .gregorian) }

    static func of(_ date: Date) -> Int64 { calendar.startOfDay(for: date).millis }
    static var today: Int64 { of(.now) }

    /// "2026", "2026-03" and "2026-03-01", with or without a time after it.
    static func read(_ text: String?) -> Int64 {
        let parts = (text ?? "").prefix(10).split(separator: "-").map { Int($0) }
        guard let year = parts.first, let year, !parts.contains(nil) else { return 0 }
        return of(year: year, month: parts.count > 1 ? parts[1] : nil, day: parts.count > 2 ? parts[2] : nil)
    }

    static func of(year: Int?, month: Int?, day: Int?) -> Int64 {
        guard let year, let date = calendar.date(from: DateComponents(year: year, month: month ?? 1, day: day ?? 1)) else { return 0 }
        return date.millis
    }

    static func parts(_ day: Int64) -> DateComponents? {
        day > 0 ? calendar.dateComponents([.year, .month, .day], from: Date(millis: day)) : nil
    }

    static func text(_ day: Int64) -> String? {
        parts(day).map { String(format: "%04d-%02d-%02d", $0.year ?? 0, $0.month ?? 0, $0.day ?? 0) }
    }
}

extension Service {
    var statuses: [Int: String] {
        switch self {
        case .mal: [1: "reading", 2: "completed", 3: "on_hold", 4: "dropped", 6: "plan_to_read", 7: "rereading"]
        case .anilist: [1: "CURRENT", 2: "COMPLETED", 3: "PAUSED", 4: "DROPPED", 5: "PLANNING", 6: "REPEATING"]
        case .mangabaka: [1: "reading", 2: "completed", 3: "paused", 4: "dropped", 5: "plan_to_read", 6: "rereading", 7: "considering"]
        case .comick: [1: "reading", 2: "completed", 3: "on_hold", 4: "dropped", 5: "plan_to_read"]
        case .drive: [:]
        }
    }

    static let reading = 1, completed = 2
    var planned: Int { self == .mal ? 6 : 5 }
    var rereading: Int? { self == .mal ? 7 : self == .comick ? nil : 6 }

    func statusName(_ code: Int) -> String {
        switch statuses[code] {
        case "CURRENT": "Reading"
        case "PAUSED": "On hold"
        case "PLANNING": "Plan to read"
        case let name?: name.replacingOccurrences(of: "_", with: " ").firstUppercased
        case nil: ""
        }
    }

    /// Whether the service counts whole chapters only.
    var wholeChapters: Bool { self == .mal || self == .anilist }
    var hasDates: Bool { self != .comick }
    var hasPrivate: Bool { self == .anilist || self == .mangabaka }

    /// The scores to choose from. AniList and MangaBaka store 0 to 100 and show it the way the
    /// account asks for, which is the `scale`.
    func scores(_ scale: String?) -> [(value: Double, label: String)] {
        switch self {
        case .drive: return []
        case .mal, .comick: return (0...10).map { (Double($0), "\($0)") }
        case .mangabaka:
            let step = [5, 10, 20, 25].first { "\($0)" == scale } ?? 1
            return stride(from: 0, through: 100, by: step).map { (Double($0), "\($0)") }
        case .anilist:
            switch scale {
            case "POINT_100": return (0...100).map { (Double($0), "\($0)") }
            case "POINT_10_DECIMAL": return (0...100).map { (Double($0), String(format: "%.1f", Double($0) / 10)) }
            case "POINT_5": return (0...5).map { ($0 == 0 ? 0 : Double($0) * 20 - 10, "\($0) ★") }
            case "POINT_3": return [(0, "-"), (35, "😦"), (60, "😐"), (85, "😊")]
            default: return (0...10).map { (Double($0) * 10, "\($0)") }
            }
        }
    }

    /// The label of the choice a score falls on. Services keep scores between two choices.
    func scoreName(_ score: Double, _ scale: String?) -> String {
        let choices = scores(scale)
        switch (self, scale) {
        case (.anilist, "POINT_5"): return "\(Int((score + 10) / 20)) ★"
        case (.anilist, "POINT_3"): return (choices.first { score <= $0.value } ?? choices[3]).label
        case (.mangabaka, _): return "\(Int(score))"
        default: return choices.last { $0.value <= score }?.label ?? ""
        }
    }

    /// A score out of ten, to compare those of several services.
    func outOfTen(_ score: Double) -> Double { self == .anilist || self == .mangabaka ? score / 10 : score }
}

extension String {
    var firstUppercased: String { prefix(1).uppercased() + dropFirst().lowercased() }
}

/// What one change of an entry changes with it, the same as on Android.
extension Track {
    /// A chapter was read here.
    mutating func read(_ chapter: Double, on service: Service, today: Int64 = TrackDay.today) {
        lastChapterRead = chapter
        guard status != Service.completed else { return }
        if finished { complete(on: service, today) }
        else if status != service.rereading { status = Service.reading }
        if status != service.rereading { begin(on: service, today) }
    }

    mutating func choose(chapter: Double, on service: Service, today: Int64 = TrackDay.today) {
        if lastChapterRead == 0, chapter > 0, status != service.rereading {
            status = Service.reading
            begin(on: service, today)
        }
        lastChapterRead = chapter
        if finished { complete(on: service, today) }
    }

    mutating func choose(status: Int, on service: Service, today: Int64 = TrackDay.today) {
        self.status = status
        guard status == Service.completed else { return }
        if totalChapters > 0 { lastChapterRead = Double(totalChapters) }
        if finishDate == 0, service.hasDates { finishDate = today }
    }

    private var finished: Bool { totalChapters > 0 && Int(lastChapterRead) == totalChapters }

    private mutating func begin(on service: Service, _ today: Int64) {
        if startDate == 0, service.hasDates { startDate = today }
    }

    private mutating func complete(on service: Service, _ today: Int64) {
        status = Service.completed
        if service.hasDates { finishDate = today }
    }
}
