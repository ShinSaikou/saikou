import SaikouRuntime
import SwiftUI
import UserNotifications

/// Where a tapped notification leads.
@MainActor @Observable final class Route {
    enum Place {
        case reader(ChapterLink), title(Book), updates, errors, queue
    }

    static let shared = Route()
    private(set) var turn = 0
    @ObservationIgnored private var place: Place?

    func go(_ place: Place) {
        self.place = place
        turn += 1
    }

    /// The place to go to, once.
    func take() -> Place? {
        defer { place = nil }
        return place
    }
}

/// The app's notifications. They tell of what happened while it was not on screen.
@MainActor final class Notices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notices()
    nonisolated static let hiddenKey = "notifications.hidden"
    static var hidden: Bool { UserDefaults.standard.bool(forKey: hiddenKey) }

    /// Each title has its own notification, up to this many.
    static let most = 20

    var library: Library?
    private let center = UNUserNotificationCenter.current()

    private enum Kind: String { case chapters, summary, errors, downloads }
    private enum Action: String { case read = "MARK_READ", view = "VIEW" }

    /// Has to be called before the app has launched, or the tap that started it is lost.
    func begin(_ library: Library) {
        self.library = library
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: Kind.chapters.rawValue, actions: [
            UNNotificationAction(identifier: Action.read.rawValue, title: "Mark as read", options: .authenticationRequired),
            UNNotificationAction(identifier: Action.view.rawValue, title: "View chapters", options: .foreground)
        ], intentIdentifiers: [])])
    }

    /// iOS asks the reader once. Later calls return what they chose.
    @discardableResult
    func allow() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }

    func denied() async -> Bool { await center.notificationSettings().authorizationStatus == .denied }

    private func post(_ kind: Kind, id: String? = nil, title: String, body: String = "", sound: Bool = true, info: [String: any Sendable] = [:]) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.userInfo) = (title, body, info)
        (content.threadIdentifier, content.categoryIdentifier) = (kind == .summary ? Kind.chapters.rawValue : kind.rawValue, kind.rawValue)
        content.sound = sound ? .default : nil
        center.add(UNNotificationRequest(identifier: id ?? kind.rawValue, content: content, trigger: nil))
    }

    // MARK: What there is to tell

    /// An update found chapters. The newest one of each title comes first.
    func chapters(_ found: [(item: Listing, news: [Chapter])]) {
        guard !found.isEmpty else { return }
        let shown = Self.hidden ? [] : found.prefix(Self.most)
        for (index, row) in shown.enumerated() {
            post(.chapters, id: Self.id(row.item.id), title: row.item.book.title, body: Self.describe(row.news), sound: index == 0,
                 info: ["book": row.item.id, "chapters": row.news.map(\.url), "numbers": row.news.map(\.chapterNumber)])
        }
        if shown.count < found.count {
            post(.summary, title: "New chapters found", body: found.count == 1 ? "For 1 title" : "For \(found.count) titles", sound: shown.isEmpty)
        }
    }

    func updateFailed(_ count: Int) {
        if count > 0 { post(.errors, title: count == 1 ? "1 update failed" : "\(count) updates failed", body: "Show errors", sound: false) }
    }

    func downloadsFailed(_ count: Int) {
        post(.downloads, title: count == 1 ? "1 chapter failed to download" : "\(count) chapters failed to download", sound: false)
    }

    func storageFull() {
        post(.downloads, title: "Downloads stopped: less than 200 MB of storage is free",
             body: "The chapters stay queued. Free some space, then start the queue again")
    }

    /// The title's chapters are being read.
    func seen(_ book: String) { center.removeDeliveredNotifications(withIdentifiers: [Self.id(book)]) }

    /// Takes back the notifications that name titles.
    func withdraw() { center.removeAllDeliveredNotifications() }

    private static func id(_ book: String) -> String { "chapters-" + book }

    static func describe(_ chapters: [Chapter]) -> String {
        let numbers = Set(chapters.map(\.chapterNumber).filter { $0 >= 0 }.map { ($0 * 100).rounded(.down) / 100 }).sorted()
        let names = numbers.map(TrackerAPI.number)
        let more = chapters.count - 1
        return switch names.count {
        case 0: chapters.count == 1 ? "1 new chapter" : "\(chapters.count) new chapters"
        case 1: "Chapter \(names[0])" + (more > 0 ? " and \(more) more" : "")
        case 2...5: "Chapters " + names.joined(separator: ", ")
        default: "Chapters " + names.prefix(5).joined(separator: ", ") + " and \(names.count - 5) more"
        }
    }

    // MARK: Taps

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let (kind, action) = (content.categoryIdentifier, response.actionIdentifier)
        let book = content.userInfo["book"] as? String, urls = content.userInfo["chapters"] as? [String] ?? []
        await open(kind, action, book, urls, content.userInfo["numbers"] as? [Double] ?? [])
    }

    func open(_ kind: String, _ action: String, _ book: String?, _ urls: [String], _ numbers: [Double] = []) {
        guard action != UNNotificationDismissActionIdentifier else { return }
        let route = Route.shared
        switch Kind(rawValue: kind) {
        case .chapters:
            guard let library, let item = book.flatMap({ library.listings[$0] }) else { return }
            // A chapter that has another address by now is known by its number.
            let chapters = urls.enumerated().compactMap { index, url in
                item.chapters.first { $0.url == url }
                    ?? item.chapters.first { $0.chapterNumber >= 0 && numbers.indices.contains(index) && $0.chapterNumber == numbers[index] }
            }
            switch Action(rawValue: action) {
            case .read: library.mark(item, chapters, read: true)
            case .view: route.go(.title(item.book))
            case nil:
                route.go(chapters.first.map { .reader(ChapterLink(book: item.book, chapter: $0, date: .now)) } ?? .title(item.book))
            }
        case .summary: route.go(.updates)
        case .errors: route.go(.errors)
        case .downloads: route.go(.queue)
        case nil: break
        }
    }
}
