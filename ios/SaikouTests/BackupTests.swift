import Foundation
@testable import SaikouRuntime
import Testing
@testable import Saikou

private let source = Source.restored(id: 7, name: "Alpha")
private let shelf = SyncCategory.key(for: "Shelf")

private func entry(_ url: String = "/first-lantern", added: Date? = Date(millis: 1_000)) -> Listing {
    let manga = Manga(url: url, title: "First Lantern", artist: "Artist", author: "Author", description: "About",
                      genre: "Drama, Quiet", status: 2, initialized: true)
    var item = Listing(book: Book(source: source, manga: manga),
                       chapters: [Chapter(url: "/2", name: "Two", chapterNumber: 2), Chapter(url: "/1", name: "One", chapterNumber: 1)],
                       added: added)
    item.categories = ["Shelf"]
    item.tracks = [Track(trackerId: 2, remoteId: 55, title: "First Lantern")]
    item.excludedScanlators = ["Beta group"]
    return item
}

private func reading(_ page: Int, finished: Bool = false, at date: Int64 = 5_000) -> ReadingPosition {
    ReadingPosition(page: page, count: 0, finished: finished, visited: Date(millis: date), timeRead: 100)
}

private func library(_ items: [Listing], _ progress: [String: [String: ReadingPosition]] = [:]) -> LibraryImage {
    LibraryImage(listings: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }), progress: progress,
                 categories: [shelf: SyncCategory(key: shelf, name: "Shelf", order: 0, flags: 0)])
}

private let repository = Repo(indexUrl: "https://example.org/index.pb", name: "Alpha", badgeLabel: "A",
                              signingKeyFingerprint: "1", website: "https://example.org", isLegacy: false, enabled: true)

private func parts(_ item: Listing) -> BackupParts {
    BackupParts(catalogs: [repository],
                settings: ["pref_theme_mode_key": .string("DARK"), "__APP_STATE_x": .bool(true), "__PRIVATE_y": .string("s")],
                sources: ["7": ["k": .string("v"), "__PRIVATE_p": .string("s")]],
                covers: [item.id: Data([1, 2, 3])])
}

/// The message inside a backup.
private func contents(_ image: LibraryImage, _ options: BackupOptions, _ parts: BackupParts) async throws -> Proto {
    try Proto(Gzip.transform(try await image.backup(options, parts)))
}

private func restore(_ data: Data, into image: LibraryImage = LibraryImage(),
                     options: RestoreOptions = RestoreOptions()) async throws -> RestorePreview {
    let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".tachibk")
    defer { try? FileManager.default.removeItem(at: file) }
    try data.write(to: file)
    return try await RestorePreview.read(file, into: image, sources: [], options: options)
}

struct BackupOptionTests {
    private let item = entry()
    private var outside: Listing {
        var other = entry("/outside", added: nil)
        other.categories = nil
        return other
    }

    private var image: LibraryImage {
        let other = outside
        return library([item, other], [item.id: ["/1": reading(3)], other.id: ["/1": reading(1)]])
    }

    private func export(_ change: (inout BackupOptions) -> Void = { _ in }) async throws -> (root: Proto, entries: [Proto]) {
        var options = BackupOptions()
        change(&options)
        let root = try await contents(image, options, parts(item))
        return (root, try (root.fields[1] ?? []).map(Proto.init))
    }

    private func preferences(_ root: Proto) -> SettingValues { SettingValues(root.fields[104] ?? []) }

    private func sourceValues(_ root: Proto) throws -> SettingValues {
        SettingValues(try (root.fields[105] ?? []).flatMap { try Proto($0).fields[2] ?? [] })
    }

    @Test func everythingButSecretsIsThereByDefault() async throws {
        let (root, entries) = try await export()
        #expect(entries.count == 2)
        #expect([2, 101, 104, 105, 106, 5001].allSatisfy { root.fields[$0] != nil })
        for field in [16, 104, 18] { #expect(entries.allSatisfy { $0.fields[field] != nil }, "field \(field)") }
        #expect(entries.contains { $0.numbers[17] != nil })
        #expect(preferences(root).keys.sorted() == ["pref_theme_mode_key"])
        #expect(try sourceValues(root).keys.sorted() == ["k"])
    }

    @Test func secretsGoAlongOnlyWhenAskedForAndAppStateStays() async throws {
        let (root, _) = try await export { $0.secrets = true }
        #expect(preferences(root).keys.sorted() == ["__PRIVATE_y", "pref_theme_mode_key"])
        #expect(try sourceValues(root).keys.sorted() == ["__PRIVATE_p", "k"])
    }

    @Test func withoutEntriesThereAreNoTitlesSourcesOrCovers() async throws {
        let (root, entries) = try await export { $0.entries = false }
        #expect(entries.isEmpty && root.fields[101] == nil && root.fields[5001] == nil)
        #expect(root.fields[2] != nil && root.fields[104] != nil)
    }

    @Test func withoutCategoriesNoneAreListedOrNumbered() async throws {
        let (root, entries) = try await export { $0.categories = false }
        #expect(root.fields[2] == nil)
        #expect(entries.count == 2 && entries.allSatisfy { $0.numbers[17] == nil })
    }

    @Test func withoutChaptersHistoryStays() async throws {
        let (_, entries) = try await export { $0.chapters = false }
        #expect(entries.allSatisfy { $0.fields[16] == nil && $0.fields[104] != nil })
    }

    @Test func withoutTrackingOrHistoryOnlyThatIsGone() async throws {
        let tracking = try await export { $0.tracking = false }.entries
        #expect(tracking.allSatisfy { $0.fields[18] == nil && $0.fields[104] != nil && $0.fields[16] != nil })
        let history = try await export { $0.history = false }.entries
        #expect(history.allSatisfy { $0.fields[104] == nil && $0.fields[18] != nil && $0.fields[16] != nil })
    }

    @Test func titlesOutsideOfTheLibraryCanBeLeftOut() async throws {
        let (_, entries) = try await export { $0.outside = false }
        #expect(entries.map { $0.string(2) } == ["/first-lantern"])
    }

    @Test func anUnreadTitleOutsideOfTheLibraryIsNeverWritten() async throws {
        let other = outside
        let root = try await contents(library([item, other]), BackupOptions(), BackupParts())
        #expect(root.fields[1]?.count == 1)
    }

    @Test func settingsRepositoriesAndSourceSettingsCanEachBeLeftOut() async throws {
        #expect(try await export { $0.settings = false }.root.fields[104] == nil)
        #expect(try await export { $0.repositories = false }.root.fields[106] == nil)
        #expect(try await export { $0.sourceSettings = false }.root.fields[105] == nil)
    }

    @Test func aBackupWithNothingInItIsRefused() async {
        let nothing = BackupOptions(entries: false, categories: false, settings: false, repositories: false, sourceSettings: false)
        #expect(nothing.isEmpty)
        await #expect(throws: TransferError.self) { try await image.backup(nothing, parts(item)) }
    }
}

struct BackupRoundTripTests {
    private func edited() -> Listing {
        var item = entry()
        item.android = AndroidMetadata(fields: [
            "title": .string("First Lantern"), "titleOverride": .string("My title"),
            "artist": .string("Artist"), "artistOverride": .string("My artist"),
            "author": .string("Author"), "authorOverride": .string("My author"),
            "description": .string("About"), "descriptionOverride": .string("My notes on it"),
            "genre": .array([.string("Drama"), .string("Quiet")]), "genreOverride": .array([.string("Mine")]),
            "status": .int(2), "statusOverride": .int(0),
            "notes": .string("Remember this"), "manualPosition": .int(4),
        ], chapters: ["/1": ChapterMetadata(bookmark: true, notes: [3: PageNote(text: "Panel", date: 9)])])
        if case .online(let from, var manga) = item.book.origin {
            manga.apply(item.android)
            item.book.origin = .online(from, manga)
        }
        return item
    }

    private func roundTrip(_ image: LibraryImage, _ parts: BackupParts = BackupParts()) async throws -> RestorePreview {
        try await restore(try await image.backup(BackupOptions(), parts))
    }

    @Test func changedDetailsComeBackAsChangesOverTheSourcesOwn() async throws {
        let item = edited()
        let preview = try await roundTrip(library([item]))
        let back = try #require(preview.image.listings[item.id])
        let fields = try #require(back.android?.fields)
        #expect(fields["title"] == .string("First Lantern") && fields["titleOverride"] == .string("My title"))
        #expect(fields["artist"] == .string("Artist") && fields["artistOverride"] == .string("My artist"))
        #expect(fields["author"] == .string("Author") && fields["authorOverride"] == .string("My author"))
        #expect(fields["description"] == .string("About") && fields["descriptionOverride"] == .string("My notes on it"))
        #expect(fields["genre"] == .array([.string("Drama"), .string("Quiet")]))
        #expect(fields["genreOverride"] == .array([.string("Mine")]))
        guard case .online(_, let manga) = back.book.origin else { Issue.record("Not an online title"); return }
        #expect(manga.title == "My title" && manga.author == "My author" && manga.genre == "Mine")
    }

    @Test func aStatusChangedToUnknownStaysUnknown() async throws {
        let item = edited()
        let back = try #require(try await roundTrip(library([item])).image.listings[item.id])
        #expect(back.android?.fields["statusOverride"] == .int(0))
        #expect(back.android?.fields["status"] == .int(2))
        guard case .online(_, let manga) = back.book.origin else { Issue.record("Not an online title"); return }
        #expect(manga.status == 0)
    }

    @Test func notesPositionExclusionsAndPageNotesComeBack() async throws {
        let item = edited()
        let back = try #require(try await roundTrip(library([item])).image.listings[item.id])
        #expect(back.android?.fields["notes"] == .string("Remember this"))
        #expect(back.android?.fields["manualPosition"] == .int(4))
        #expect(back.excludedScanlators == ["Beta group"])
        #expect(back.android?.chapters["/1"]?.bookmark == true)
        #expect(back.android?.chapters["/1"]?.notes?[3]?.text == "Panel")
        #expect(back.chapters.map(\.url) == ["/2", "/1"])
    }

    @Test func aChosenCoverComesBackWithItsTitle() async throws {
        let item = entry()
        let preview = try await roundTrip(library([item]), BackupParts(covers: [item.id: Data([1, 2, 3])]))
        #expect(preview.covers.map(\.book.id) == [item.id])
        #expect(preview.covers.first?.image == Data([1, 2, 3]))
    }

    @Test func settingsAndSourceSettingsComeBackUnderTheAppsNames() async throws {
        let item = entry()
        let sent = BackupParts(settings: ["pref_chapter_swipe_start_action": .string("Download")],
                               sources: ["7": ["k": .set(["a"])]])
        let preview = try await roundTrip(library([item]), sent)
        #expect(preview.settings == sent.settings)
        #expect(preview.sourceSettings == sent.sources)
        #expect(preview.missing == ["7": "Alpha"])
        #expect(preview.trackers == [2])
    }

    @Test func categoriesAreNumberedTheWayTheSettingsReferToThem() async throws {
        let image = library([entry()])
        #expect(image.settingPlace.categories == [1: shelf])
        let preview = try await roundTrip(image)
        #expect(preview.numbers == [1: shelf])
    }

    @Test func aRestoredTitleGetsAnEstimate() async throws {
        let item = entry()
        let back = try #require(try await roundTrip(library([item])).image.listings[item.id])
        let rhythm = try #require(back.rhythm)
        #expect(!rhythm.chosen && rhythm.days == 7)
    }

    @Test func anIntervalChosenHereStaysThroughARestore() async throws {
        var item = entry()
        let data = try await library([item]).backup()
        item.rhythm = Rhythm(days: 3, chosen: true, next: .distantPast)
        let back = try #require(try await restore(data, into: library([item])).image.listings[item.id])
        #expect(back.rhythm?.chosen == true && back.rhythm?.days == 3)
        #expect(back.rhythm?.next != .distantPast)
    }

    @Test func theIntervalIsNotInABackup() async throws {
        var chosen = entry()
        chosen.rhythm = Rhythm(days: 3, chosen: true, next: Date(millis: 9_000_000))
        let with = try Gzip.transform(try await library([chosen]).backup())
        let without = try Gzip.transform(try await library([entry()]).backup())
        #expect(with == without)
    }

    @Test func theIntervalIsNotInTheSyncRows() throws {
        var chosen = entry()
        chosen.rhythm = Rhythm(days: 3, chosen: true, next: Date(millis: 9_000_000))
        let text = String(decoding: try library([chosen]).rows(for: chosen).data, as: UTF8.self)
        #expect(text.contains("First Lantern"))
        for name in ["rhythm", "nextUpdate", "fetchInterval", "9000000"] { #expect(!text.contains(name), "\(name)") }
    }

    @Test func restoringMergesAndKeepsTheFurtherReading() async throws {
        let item = entry()
        let old = library([item], [item.id: ["/1": reading(3, at: 1_000), "/2": reading(2, at: 1_000)]])
        var mine = item
        mine.categories = ["Other"]
        mine.chapters = [Chapter(url: "/1", name: "One", chapterNumber: 1)]
        var current = library([mine], [item.id: ["/1": reading(12, finished: true, at: 8_000)]])
        current.categories[SyncCategory.key(for: "Other")] =
            SyncCategory(key: SyncCategory.key(for: "Other"), name: "Other", order: 1, flags: 0)
        let preview = try await restore(try await old.backup(), into: current)
        let kept = try #require(preview.image.progress[item.id]?["/1"])
        #expect(kept.page == 12 && kept.finished && kept.visited == Date(millis: 8_000))
        #expect(preview.image.progress[item.id]?["/2"]?.page == 2)
        #expect(preview.image.listings[item.id]?.chapters.map(\.url) == ["/1", "/2"])
        #expect(preview.image.listings[item.id]?.categories == ["Other", "Shelf"])
        #expect(preview.titles == 1 && preview.merged == 1)
    }

    @Test func aChapterMarkedUnreadSinceStaysUnread() async throws {
        let item = entry()
        let old = library([item], [item.id: ["/1": reading(3, finished: true)]])
        var unread = reading(0)
        unread.readModifiedAt = 9_000
        let preview = try await restore(try await old.backup(), into: library([item], [item.id: ["/1": unread]]))
        #expect(preview.image.progress[item.id]?["/1"]?.finished == false)
    }

    /// The other app restores history for a chapter that the library already has.
    @Test func historyWithoutChaptersReachesTheChaptersAlreadyThere() async throws {
        let item = entry()
        let data = try await library([item], [item.id: ["/1": reading(3)]]).backup(BackupOptions(chapters: false))
        let preview = try await restore(data, into: library([item]))
        #expect(preview.image.progress[item.id]?["/1"]?.visited == Date(millis: 5_000))
    }

    /// Android's rule is favourite OR favourite, so a backup brings a removed title back.
    @Test func aTitleRemovedSinceTheBackupReturnsToTheLibrary() async throws {
        let item = entry()
        let data = try await library([item]).backup()
        var removed = item
        removed.added = nil
        removed.favoriteModifiedAt = 9_000
        let preview = try await restore(data, into: library([removed]))
        let back = try #require(preview.image.listings[item.id])
        #expect(back.added != nil)
        // The removal must lose the next sync too.
        #expect(back.favoriteModifiedAt.map { $0 > 9_000 } == true)
    }

    @Test func aTitleReadOutsideOfTheLibraryStaysOutside() async throws {
        let item = entry(added: nil)
        let preview = try await roundTrip(library([item], [item.id: ["/1": reading(3)]]))
        #expect(preview.image.listings[item.id] != nil && preview.image.listings[item.id]?.added == nil)
    }
}

struct RestoreOptionTests {
    private func preview(_ change: (inout RestoreOptions) -> Void) async throws -> RestorePreview {
        let item = entry()
        var options = RestoreOptions()
        change(&options)
        return try await restore(try await library([item]).backup(BackupOptions(), parts(item)), options: options)
    }

    @Test func categoriesCanBeTakenWithoutEntries() async throws {
        let result = try await preview { $0.entries = false }
        #expect(result.image.listings.isEmpty && result.titles == 0 && result.covers.isEmpty)
        #expect(result.image.categories[shelf]?.name == "Shelf")
    }

    @Test func entriesCanBeTakenWithoutCategories() async throws {
        let result = try await preview { $0.categories = false }
        #expect(result.image.categories.isEmpty)
        #expect(result.image.listings.values.first?.categories == [])
    }

    @Test func settingsOffLeavesOnlyTheSettingsOut() async throws {
        let result = try await preview { $0.settings = false }
        #expect(result.settings.isEmpty)
        #expect(!result.sourceSettings.isEmpty && !result.catalogs.isEmpty)
    }

    @Test func repositoriesAndSourceSettingsCanBeTurnedOff() async throws {
        #expect(try await preview { $0.repositories = false }.catalogs == [])
        #expect(try await preview { $0.sourceSettings = false }.sourceSettings == [:])
    }

    @Test func installingAloneRestoresNothing() {
        let only = RestoreOptions(entries: false, categories: false, settings: false, repositories: false,
                                  sourceSettings: false, install: true)
        #expect(only.isEmpty)
        #expect(!RestoreOptions().isEmpty)
    }

    @Test func onlyASourcesOwnSettingsMayBeWrittenByName() async throws {
        var archive = Frame()
        for name in ["source_12", "source_x", "app_preferences"] {
            var row = Frame()
            row.text(1, name)
            (["k": .bool(true)] as SettingValues).write(2, to: &row)
            archive.bytes(105, row.data)
        }
        #expect(try await restore(archive.data).sourceSettings.keys.sorted() == ["12"])
    }

    @Test func aFileThatIsNoBackupIsRefused() async {
        for bytes in [Data("{}".utf8), Data("not a backup".utf8), Data()] {
            await #expect(throws: TransferError.self) { try await restore(bytes) }
        }
    }
}

struct RestoreReportTests {
    @Test func aSavedReportLoadsAsItWas() throws {
        let name = "backup-tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(RestoreReport.load(defaults) == nil)
        var report = RestoreReport(added: 2, merged: 1, failed: 3, covers: 1, groups: 1, settings: 4, kept: 5,
                                   refused: ["pref_app_theme"], sources: 1, missing: ["7": "Alpha"], trackers: [2])
        report.extensions.waiting = [.init(package: "org.test.a", name: "Alpha", repository: "https://example.org", title: "Beta")]
        report.errors = ["Broken"]
        report.stopped = true
        report.save(defaults)
        #expect(RestoreReport.load(defaults) == report)
    }

    @Test func theSummaryListsWhatWasInstalledAndWhatIsLeft() {
        var report = ExtensionReport()
        report.installed = ["Alpha", "Beta"]
        report.untrusted = ["Beta"]
        report.notFound = ["Gamma"]
        report.errors = ["Broken"]
        #expect(report.summary == "Installed: Alpha, Beta\nTrust to use: Beta\nNot in any repository: Gamma\nBroken")
        #expect(ExtensionReport().summary == "All sources are available.")
    }

    @Test func theSummaryNamesTheExtensionsStillWaiting() {
        var report = ExtensionReport()
        report.waiting = ["Alpha", "Beta"].map {
            .init(package: "org.test." + $0, name: $0, repository: "https://example.org/index.pb", title: "Sample")
        }
        report.errors = ["Broken"]
        #expect(report.summary == "Left out, as the repository has another key now: Alpha, Beta\nBroken")
    }
}

struct AutomaticBackupTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func due(hours: Int?, lastHoursAgo: Double?) throws -> Bool {
        let name = "backup-tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        if let hours { defaults.set(hours, forKey: AutomaticBackups.hoursKey) }
        if let lastHoursAgo { defaults.set(now.timeIntervalSince1970 - lastHoursAgo * 3600, forKey: AutomaticBackups.lastKey) }
        return AutomaticBackups.due(defaults, now: now)
    }

    @Test func isDueWhenItNeverRan() throws { #expect(try due(hours: nil, lastHoursAgo: nil)) }

    @Test func isNeverDueWhenOff() throws { #expect(try !due(hours: 0, lastHoursAgo: nil)) }

    @Test func waitsForTheIntervalToPass() throws {
        #expect(try !due(hours: nil, lastHoursAgo: 11.9))
        #expect(try due(hours: nil, lastHoursAgo: 12))
        #expect(try !due(hours: 48, lastHoursAgo: 47))
        #expect(try due(hours: 6, lastHoursAgo: 7))
    }

    @Test func listsItsOwnFilesNewestFirst() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, age) in [("com.shinsaikou_old.tachibk", 300.0), ("com.shinsaikou_new.tachibk", 100),
                            ("com.shinsaikou_mid.tachibk", 200), ("saikou-backup.tachibk", 0), ("com.shinsaikou_x.txt", 0)] {
            let url = folder.appending(path: name)
            try Data("abc".utf8).write(to: url)
            try FileManager.default.setAttributes([.creationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        let files = AutomaticBackups.files(in: folder)
        #expect(files.map(\.url.lastPathComponent)
            == ["com.shinsaikou_new.tachibk", "com.shinsaikou_mid.tachibk", "com.shinsaikou_old.tachibk"])
        #expect(files.map(\.bytes) == [3, 3, 3])
    }

    /// The runtime here never starts, so the repositories and the source settings can't be read.
    /// The app's own folder and settings are used, and put back afterwards.
    @MainActor @Test func aBackupWithAPartLeftOutIsWrittenAndPushesOutNoOlderOne() async throws {
        let files = FileManager.default, directory = AutomaticBackups.directory
        let aside = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let had = files.fileExists(atPath: directory.path)
        if had { try files.moveItem(at: directory, to: aside) }
        let defaults = UserDefaults.standard
        let keys = [AutomaticBackups.hoursKey, AutomaticBackups.keepKey, AutomaticBackups.lastKey]
        let before = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) }
            try? files.removeItem(at: directory)
            if had { try? files.moveItem(at: aside, to: directory) }
            try? files.removeItem(at: folder)
        }
        defaults.set(12, forKey: AutomaticBackups.hoursKey)
        defaults.set(2, forKey: AutomaticBackups.keepKey)
        defaults.removeObject(forKey: AutomaticBackups.lastKey)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let older = (1...3).map { "com.shinsaikou_2001-01-0\($0)_00-00.tachibk" }
        for (age, name) in older.reversed().enumerated() {
            let url = directory.appending(path: name)
            try Data("abc".utf8).write(to: url)
            try files.setAttributes([.creationDate: Date.now.addingTimeInterval(-Double(age + 1) * 86_400)], ofItemAtPath: url.path)
        }
        let library = Library(folder: folder)
        library.save(entry())
        let runtime = RuntimeModel()

        // Without this the run below would prove nothing about pruning.
        #expect(try await library.backup(runtime: runtime).omitted == ["extension repositories", "source settings"])
        await AutomaticBackups.runIfDue(library, runtime: runtime)

        #expect(library.error == nil)
        let names = AutomaticBackups.files().map(\.url.lastPathComponent)
        #expect(names.count == 4)
        #expect(Set(names).isSuperset(of: older))
        #expect(defaults.double(forKey: AutomaticBackups.lastKey) > 0)
    }

    @Test func aMissingFolderHasNoFiles() {
        #expect(AutomaticBackups.files(in: URL.temporaryDirectory.appending(path: UUID().uuidString)).isEmpty)
    }

    @Test func namesFilesByLocalDateAndMinute() throws {
        let parts = DateComponents(year: 2031, month: 3, day: 4, hour: 5, minute: 6, second: 59)
        let date = try #require(Calendar(identifier: .gregorian).date(from: parts))
        #expect(AutomaticBackups.name(date) == "com.shinsaikou_2031-03-04_05-06.tachibk")
    }
}
