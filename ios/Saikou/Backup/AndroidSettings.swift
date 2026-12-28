import Foundation
import LocalAuthentication

/// Where settings are read and written, and which number the backup gives each category.
struct SettingPlace {
    var defaults: UserDefaults = .standard
    /// The categories' keys by number.
    var categories: [Int64: String] = [:]

    /// The number of a category. Having none counts as one, as on Android.
    fileprivate func number(_ key: String) -> Int64? {
        key == NewTitles.none ? 0 : categories.first { $0.value == key }?.key
    }

    fileprivate func key(_ number: Int64) -> String? { number == 0 ? NewTitles.none : categories[number] }
}

/// Settings that are stored together under one key.
protocol SettingGroup {
    static var key: String { get }
    static func load(from defaults: UserDefaults) -> Self
    func save(to defaults: UserDefaults)
}

/// One of Android's settings and how it is stored here.
struct SettingLink {
    let key: String
    let read: (SettingPlace) -> SettingValue?
    /// False when the app has nothing like the value.
    let write: (SettingValue, SettingPlace) -> Bool
    /// Whether anything was chosen here. While nothing was, the other app is left its own default.
    var chosen: (SettingPlace) -> Bool = { _ in true }
}

extension SettingLink {
    static func flag(_ key: String, _ own: String, inverted: Bool = false) -> Self {
        Self(key: key) { ($0.defaults.object(forKey: own) as? Bool).map { .bool($0 != inverted) } } write: { value, place in
            guard case .bool(let on) = value else { return false }
            place.defaults.set(on != inverted, forKey: own)
            return true
        }
    }

    static func number(_ key: String, _ own: String, _ range: ClosedRange<Int>) -> Self {
        Self(key: key) { ($0.defaults.object(forKey: own) as? Int).map { .int(Int32(clamping: $0)) } } write: { value, place in
            guard case .int(let n) = value, range.contains(Int(n)) else { return false }
            place.defaults.set(Int(n), forKey: own)
            return true
        }
    }

    /// `names` has what Android calls each value.
    static func choice<Value: Equatable>(_ key: String, _ own: String, _ names: KeyValuePairs<String, Value>) -> Self {
        Self(key: key) { place in
            let value = place.defaults.object(forKey: own) as? Value
            return names.first { $0.value == value }.map { .string($0.key) }
        } write: { value, place in
            guard case .string(let name) = value, let match = names.first(where: { $0.key == name }) else { return false }
            place.defaults.set(match.value, forKey: own)
            return true
        }
    }

    /// A setting of a group. `write` says whether it could use the value.
    static func group<Group: SettingGroup>(
        _ key: String, _ type: Group.Type, read: @escaping (Group, SettingPlace) -> SettingValue?,
        write: @escaping (inout Group, SettingValue, SettingPlace) -> Bool
    ) -> Self {
        Self(key: key) { read(.load(from: $0.defaults), $0) } write: { value, place in
            var group = Group.load(from: place.defaults)
            guard write(&group, value, place) else { return false }
            group.save(to: place.defaults)
            return true
        } chosen: { $0.defaults.data(forKey: Group.key) != nil }
    }

    static func flag<Group: SettingGroup>(_ key: String, _ path: WritableKeyPath<Group, Bool>, inverted: Bool = false) -> Self {
        group(key, Group.self) { group, _ in .bool(group[keyPath: path] != inverted) } write: { group, value, _ in
            guard case .bool(let on) = value else { return false }
            group[keyPath: path] = on != inverted
            return true
        }
    }

    static func number<Group: SettingGroup>(_ key: String, _ path: WritableKeyPath<Group, Int>, _ range: ClosedRange<Int>) -> Self {
        group(key, Group.self) { group, _ in .int(Int32(clamping: group[keyPath: path])) } write: { group, value, _ in
            guard case .int(let n) = value, range.contains(Int(n)) else { return false }
            group[keyPath: path] = Int(n)
            return true
        }
    }

    static func choice<Group: SettingGroup, Value: Equatable>(
        _ key: String, _ path: WritableKeyPath<Group, Value>, _ names: KeyValuePairs<String, Value>
    ) -> Self {
        group(key, Group.self) { group, _ in names.first { $0.value == group[keyPath: path] }.map { .string($0.key) } } write: { group, value, _ in
            guard case .string(let name) = value, let match = names.first(where: { $0.key == name }) else { return false }
            group[keyPath: path] = match.value
            return true
        }
    }

    /// A set in which each name stands for a switch.
    static func switches<Group: SettingGroup>(_ key: String, _ paths: KeyValuePairs<String, WritableKeyPath<Group, Bool>>) -> Self {
        group(key, Group.self) { group, _ in
            .set(Set(paths.filter { group[keyPath: $0.value] }.map(\.key)))
        } write: { group, value, _ in
            guard case .set(let names) = value else { return false }
            for (name, path) in paths { group[keyPath: path] = names.contains(name) }
            return true
        }
    }

    static func names<Group: SettingGroup>(_ key: String, _ path: WritableKeyPath<Group, Set<String>>) -> Self {
        group(key, Group.self) { group, _ in .set(group[keyPath: path]) } write: { group, value, _ in
            guard case .set(let names) = value else { return false }
            group[keyPath: path] = names
            return true
        }
    }

    /// Categories by number. The ones chosen here stay chosen. `other` has the opposite choice. Android
    /// keeps some of these lists as one text with commas.
    static func categories<Group: SettingGroup>(
        _ key: String, _ path: WritableKeyPath<Group, Set<String>>, not other: WritableKeyPath<Group, Set<String>>? = nil, joined: Bool = false
    ) -> Self {
        group(key, Group.self) { group, place in
            let numbers = group[keyPath: path].compactMap(place.number).sorted().map(String.init)
            return joined ? .string(numbers.joined(separator: ",")) : .set(Set(numbers))
        } write: { group, value, place in
            let numbers: Set<String>
            switch value {
            case .set(let names) where !joined: numbers = names
            case .string(let text) where joined: numbers = Set(text.split(separator: ",").map(String.init))
            default: return false
            }
            let keys = Set(numbers.compactMap(Int64.init).compactMap(place.key))
            guard numbers.isEmpty || !keys.isEmpty else { return false }
            group[keyPath: path].formUnion(keys)
            if let other { group[keyPath: other].subtract(keys) }
            return true
        }
    }
}

/// The app's settings under the names and with the values the Android app gives them.
enum AndroidSettings {
    /// One of Android's settings that a restored backup held and this app has no use for. The next
    /// backup has it again.
    private struct Kept: Codable {
        let value: SettingValue
        /// What this app had instead. Once that changes, someone chose something else here.
        var own: SettingValue?
    }

    static let keptKey = "backup.kept"

    private static func stored(_ defaults: UserDefaults) -> [String: Kept] {
        defaults.data(forKey: keptKey).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
    }

    static func kept(_ defaults: UserDefaults = .standard) -> SettingValues { stored(defaults).mapValues(\.value) }

    static func read(_ place: SettingPlace = SettingPlace()) -> SettingValues {
        let kept = stored(place.defaults)
        return links.reduce(into: kept.mapValues(\.value)) { values, link in
            guard link.chosen(place), let value = link.read(place) else { return }
            if let kept = kept[link.key], kept.own == value { return }
            values[link.key] = value
        }
    }

    struct Outcome: Equatable {
        var applied = 0
        var kept = 0
        /// The names of those whose value has no counterpart here.
        var refused: [String] = []
    }

    static func restore(_ values: SettingValues, to place: SettingPlace = SettingPlace()) -> Outcome {
        let known = Dictionary(uniqueKeysWithValues: links.map { ($0.key, $0) })
        var outcome = Outcome(), kept = stored(place.defaults)
        for (key, value) in values.portable(secrets: false).sorted(by: { $0.key < $1.key }) where !dropped.contains(key) {
            if let link = known[key] {
                let applied = link.write(value, place)
                if applied { outcome.applied += 1 } else { outcome.refused.append(key) }
                // Kept until something else is chosen here. The categories' numbers mean nothing outside of their
                // file, and of the lock the next backup says what this device has.
                kept[key] = applied || key.contains("categor") || key == "use_biometric_lock" ? nil : Kept(value: value, own: link.read(place))
            } else {
                kept[key] = Kept(value: value)
                outcome.kept += 1
            }
        }
        // A file could hold anything. What takes more room than settings do isn't kept.
        if let data = try? JSONEncoder().encode(kept), data.count <= 256 << 10 {
            place.defaults.set(kept.isEmpty ? nil : data, forKey: keptKey)
        } else { outcome.kept = 0 }
        return outcome
    }

    /// The repositories are restored on their own. The others hold categories' numbers.
    private static let dropped: Set = [
        "extension_repos", "pref_filter_updates_excluded_categories",
    ]

    // MARK: Names in the file

    /// The file crosses the two swipes, has other names for two settings, and says of the downloads
    /// of a migration whether they stay behind.
    static func file(_ values: SettingValues) -> SettingValues {
        var file = crossed(values)
        file["pref_filter_library_interval_custom"] = file.removeValue(forKey: "pref_filter_library_interval_custom_v2")
        file["save_chapter_as_cbz"] = file["saikou_save_chapter_as_cbz"]
        return file
    }

    static func app(_ file: SettingValues) -> SettingValues {
        var values = crossed(file)
        if let custom = values.removeValue(forKey: "pref_filter_library_interval_custom") {
            values["pref_filter_library_interval_custom_v2"] = custom
        }
        let archives = values.removeValue(forKey: "save_chapter_as_cbz")
        values["saikou_save_chapter_as_cbz"] = values["saikou_save_chapter_as_cbz"] ?? archives
        return values
    }

    private static func crossed(_ values: SettingValues) -> SettingValues {
        var result = values
        let swipes = ["pref_chapter_swipe_start_action", "pref_chapter_swipe_end_action"]
        (result[swipes[0]], result[swipes[1]]) = (values[swipes[1]], values[swipes[0]])
        if case .int(let flags) = values["migration_flags"] { result["migration_flags"] = .int(flags ^ Int32(MigrationFlags.downloads.rawValue)) }
        return result
    }

    // MARK: The settings

    static var links: [SettingLink] { appearance + library + updates + downloads + browse + other + reader }

    private static let rules: KeyValuePairs<String, UpdateRule> = ["DISABLED": .any, "ENABLED_IS": .include, "ENABLED_NOT": .exclude]
    private static let layouts: KeyValuePairs<String, ShelfLayout> = [
        "COMPACT_GRID": .compact, "COMFORTABLE_GRID": .comfortable, "COVER_ONLY_GRID": .covers, "LIST": .list,
    ]

    private static var appearance: [SettingLink] { [
        .choice("pref_theme_mode_key", "themeMode", ["SYSTEM": "System", "LIGHT": "Light", "DARK": "Dark"]),
        .choice("pref_app_theme", "appTheme", [
            "DEFAULT": "Saikou", "CATPPUCCIN": "Catppuccin", "GREEN_APPLE": "Green Apple", "LAVENDER": "Lavender",
            "MIDNIGHT_DUSK": "Midnight Dusk", "MONOCHROME": "Monochrome", "NORD": "Nord", "STRAWBERRY_DAIQUIRI": "Strawberry",
            "TAKO": "Tako", "TEALTURQUOISE": "Teal & Turquoise", "TIDAL_WAVE": "Tidal Wave", "TOKYONIGHT": "Tokyo Night",
            "YINYANG": "Yin & Yang", "YOTSUBA": "Yotsuba",
        ]),
        .flag("pref_theme_dark_amoled_key", "blackTheme"),
        .flag("relative_time_v2", DayStyle.relativeKey),
        SettingLink(key: "app_date_format") { $0.defaults.string(forKey: DayStyle.formatKey).map(SettingValue.string) } write: { value, place in
            guard case .string(let format) = value, DayText.formats.contains(format) else { return false }
            place.defaults.set(format, forKey: DayStyle.formatKey)
            return true
        },
    ] }

    private static let sorts: KeyValuePairs<String, ShelfSort> = [
        "ALPHABETICAL": .title, "LAST_READ": .read, "LAST_MANGA_UPDATE": .updated, "UNREAD_COUNT": .unread, "TOTAL_CHAPTERS": .count,
        "LATEST_CHAPTER": .latest, "CHAPTER_FETCH_DATE": .fetched, "DATE_ADDED": .added, "RANDOM": .random,
    ]

    private static var library: [SettingLink] { [
        .choice("pref_display_mode_library", \LibraryDisplay.layout, layouts),
        .number("pref_library_columns_portrait_key", \LibraryDisplay.columns, 0...10),
        .group("library_sorting_mode", LibraryDisplay.self) { display, _ in
            sorts.first { $0.value == display.sort }.map { .string($0.key + (display.descending ? ",DESCENDING" : ",ASCENDING")) }
        } write: { display, value, _ in
            guard case .string(let text) = value else { return false }
            let parts = text.split(separator: ",")
            guard parts.count == 2, let sort = sorts.first(where: { $0.key == parts[0] }) else { return false }
            (display.sort, display.descending) = (sort.value, parts[1] == "DESCENDING")
            return true
        },
        .number("library_random_sort_seed", \LibraryDisplay.seed, 0...Int(Int32.max)),
        .choice("pref_filter_library_downloaded_v2", \LibraryDisplay[.downloaded], rules),
        .choice("pref_filter_library_unread_v2", \LibraryDisplay[.unread], rules),
        .choice("pref_filter_library_started_v2", \LibraryDisplay[.started], rules),
        .choice("pref_filter_library_bookmarked_v2", \LibraryDisplay[.bookmarked], rules),
        .choice("pref_filter_library_completed_v2", \LibraryDisplay[.completed], rules),
        .choice("pref_filter_library_interval_custom_v2", \LibraryDisplay[.interval], rules),
        .flag("display_download_badge", \LibraryDisplay.showDownloads),
        .flag("display_unread_badge", \LibraryDisplay.showUnread),
        .flag("display_local_badge", \LibraryDisplay.showLocal),
        .flag("display_language_badge", \LibraryDisplay.showLanguage),
        .flag("display_continue_reading_button", \LibraryDisplay.showContinue),
        .flag("display_category_tabs", \LibraryDisplay.showCategories),
        .flag("display_number_of_items", \LibraryDisplay.showCounts),
        SettingLink(key: "default_category") { place in
            guard let key = place.defaults.string(forKey: NewTitles.key) else { return nil }
            return key == NewTitles.ask ? .int(-1) : place.number(key).map { .int(Int32(clamping: $0)) }
        } write: { value, place in
            guard case .int(let n) = value, let key = n == -1 ? NewTitles.ask : place.key(Int64(n)) else { return false }
            place.defaults.set(key, forKey: NewTitles.key)
            return true
        },
    ] }

    private static let swipes: KeyValuePairs = ["Disabled": "none", "ToggleBookmark": "bookmark", "ToggleRead": "read", "Download": "download"]
    private static let ruleNames: KeyValuePairs = ["DISABLED": "Any", "ENABLED_IS": "Include", "ENABLED_NOT": "Exclude"]

    private static var updates: [SettingLink] { [
        .number("pref_library_update_interval_key", \UpdateRules.hours, 0...168),
        .switches("library_update_restriction", ["wifi": \UpdateRules.wifi, "network_not_metered": \.unmetered, "ac": \.charging]),
        .switches("library_update_manga_restriction", [
            "manga_ongoing": \UpdateRules.skipCompleted, "manga_fully_read": \.skipUnread, "manga_started": \.skipUnstarted,
            "manga_outside_release_period": \.skipUndue,
        ]),
        .categories("library_update_categories", \UpdateRules.categories.include),
        .categories("library_update_categories_exclude", \UpdateRules.categories.exclude, not: \.categories.include),
        .categories("pref_filter_upcoming_included_categories", \UpcomingRules.categories.include, joined: true),
        .categories("pref_filter_upcoming_excluded_categories", \UpcomingRules.categories.exclude, not: \.categories.include, joined: true),
        .flag("auto_update_metadata", \UpdateRules.details),
        .switches("mark_duplicate_read_chapter_read", ["existing": \UpdateRules.copiesAfterReading, "new": \.copiesWhenFound]),
        .choice("pref_chapter_swipe_start_action", ChapterSwipe.leftKey, swipes),
        .choice("pref_chapter_swipe_end_action", ChapterSwipe.rightKey, swipes),
        .flag("pref_history_hide_nsfw", "history.hideAdult"),
        .choice("pref_filter_updates_unread", "updates.unread", ruleNames),
        .choice("pref_filter_updates_started", "updates.started", ruleNames),
        .choice("pref_filter_updates_downloaded", "updates.downloaded", ruleNames),
        .choice("pref_filter_updates_bookmarked", "updates.bookmarked", ruleNames),
        // Android's list can show several categories, this one all of them or one.
        SettingLink(key: "pref_filter_updates_included_categories") { place in
            place.defaults.string(forKey: "updates.category").map { key in .string(place.number(key).map(String.init) ?? "") }
        } write: { value, place in
            guard case .string(let list) = value else { return false }
            let numbers = list.split(separator: ",").compactMap { Int64($0) }
            guard numbers.count < 2 else { return false }
            guard let number = numbers.first else {
                place.defaults.set("", forKey: "updates.category")
                return true
            }
            guard let key = place.categories[number] else { return false }
            place.defaults.set(key, forKey: "updates.category")
            return true
        },
    ] }

    private static var downloads: [SettingLink] { [
        .flag("pref_download_only_over_wifi_key", Downloads.wifiOnly),
        .number("download_parallel_page_limit", \DownloadRules.pages, 1...15),
        .flag("pref_remove_after_marked_as_read_key", \DownloadRules.deleteMarked),
        .number("remove_after_read_slots", \DownloadRules.deleteRead, -1...4),
        .flag("pref_remove_bookmarked", \DownloadRules.deleteBookmarked),
        .categories("remove_exclude_categories", \DownloadRules.keep),
        .flag("download_new", \DownloadRules.new),
        .flag("download_new_unread_chapters_only", \DownloadRules.skipCopies),
        .categories("download_new_categories", \DownloadRules.categories.include),
        .categories("download_new_categories_exclude", \DownloadRules.categories.exclude, not: \.categories.include),
        .number("auto_download_while_reading", \DownloadRules.ahead, 0...10),
    ] }

    private static var browse: [SettingLink] { [
        .group("source_languages", SourcePreferences.self) { sources, _ in sources.languages.map(SettingValue.set) } write: { sources, value, _ in
            guard case .set(let languages) = value else { return false }
            (sources.languages, sources.hiddenLanguages) = (languages, [])
            return true
        },
        .names("hidden_catalogues", \SourcePreferences.hiddenSources),
        .names("pinned_catalogues", \SourcePreferences.pinned),
        .flag("show_nsfw_source", \SourcePreferences.hideAdult, inverted: true),
        .group("browse_hide_in_library_items", SourcePreferences.self) { sources, _ in sources.hideSaved.map(SettingValue.bool) } write: { sources, value, _ in
            guard case .bool(let hide) = value else { return false }
            sources.hideSaved = hide
            return true
        },
        .choice("pref_display_mode_catalogue", SourceFeed.layoutKey, [
            "COMPACT_GRID": ShelfLayout.compact.rawValue, "COMFORTABLE_GRID": ShelfLayout.comfortable.rawValue,
            "COVER_ONLY_GRID": ShelfLayout.covers.rawValue, "LIST": ShelfLayout.list.rawValue,
        ]),
        .choice("pref_migration_sorting", "migrate.byCount", ["ALPHABETICAL": false, "TOTAL": true]),
        .choice("pref_migration_direction", "migrate.descending", ["ASCENDING": false, "DESCENDING": true]),
        .number("migration_flags", \MigrationRules.flags, 0...127),
        .group("migration_sources", MigrationRules.self) { rules, _ in .string(rules.sources.joined(separator: ",")) } write: { rules, value, _ in
            guard case .string(let list) = value else { return false }
            rules.sources = list.split(separator: ",").compactMap { Int64($0).map(String.init) }
            return true
        },
        .flag("migration_deep_search", \MigrationRules.deep),
        .flag("migration_prioritize_by_chapters", \MigrationRules.byChapters),
        .flag("migration_hide_unmatched", \MigrationRules.hideUnmatched),
        .flag("migration_hide_without_updates", \MigrationRules.hideWithoutUpdates),
    ] }

    private static var other: [SettingLink] { [
        .flag("pref_auto_update_manga_sync_key", TrackerLink.automatic),
        .choice("pref_auto_update_manga_on_mark_read", MarkedChapters.key, ["ALWAYS": "Always", "ASK": "Ask", "NEVER": "Never"]),
        // The account says how it scores, so a restored value has nothing to change here.
        SettingLink(key: "anilist_score_type") { $0.defaults.string(forKey: Service.anilist.key + ".scale").map(SettingValue.string) } write: { _, _ in true },
        SettingLink(key: "mangabaka_score_type") {
            $0.defaults.string(forKey: Service.mangabaka.key + ".scale").map { .string("STEP_" + $0) }
        } write: { _, _ in true },
        SettingLink(key: "use_biometric_lock") { ($0.defaults.object(forKey: "privacy.lock") as? Bool).map(SettingValue.bool) } write: { value, place in
            guard case .bool(let lock) = value else { return false }
            // Taking the lock off asks who is there, which a file can't answer.
            guard lock || !place.defaults.bool(forKey: "privacy.lock") else { return false }
            // Without a passcode on the phone nothing could unlock the app again.
            guard !lock || LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
            place.defaults.set(lock, forKey: "privacy.lock")
            return true
        },
        .choice("secure_screen_v2", "privacy.hide", ["ALWAYS": true, "NEVER": false]),
        .flag("hide_notification_content", Notices.hiddenKey),
        .number("backup_interval", AutomaticBackups.hoursKey, 0...168),
    ] }

    private static let inversions: KeyValuePairs = ["NONE": "none", "HORIZONTAL": "horizontal", "VERTICAL": "vertical", "BOTH": "both"]

    private static let modes: KeyValuePairs<String, ReadingMode> = [
        "LEFT_TO_RIGHT": .leftToRight, "RIGHT_TO_LEFT": .rightToLeft, "VERTICAL": .vertical, "WEBTOON": .strip, "CONTINUOUS_VERTICAL": .continuous,
    ]

    private static var reader: [SettingLink] { [
        SettingLink(key: "pref_default_reading_mode_key") { place in
            place.defaults.string(forKey: "mode").flatMap(ReadingMode.init).map { .int(Int32($0.flags)) }
        } write: { value, place in
            guard case .int(let n) = value, let mode = ReadingMode.allCases.first(where: { $0.flags == Int64(n) }) else { return false }
            place.defaults.set(mode.rawValue, forKey: "mode")
            return true
        },
        .number("pref_default_orientation_type_key", "reader.rotation", among: Rotation.self),
        .number("pref_reader_theme_key", "reader.background", among: ReaderBackground.self),
        .number("pref_double_tap_anim_speed", "reader.zoomTime", 0...2000),
        .flag("pref_show_reading_mode", "reader.showMode"),
        .flag("reader_navigation_overlay_on_start", "reader.showZones"),
        .flag("reader_navigation_overlay_new_user", "reader.sawZones", inverted: true),
        .flag("pref_enable_transitions_key", "reader.animate"),
        .flag("fullscreen", "reader.fullscreen"),
        .flag("cutout_short", "reader.cutout"),
        .flag("pref_keep_screen_on_key", "reader.keepAwake"),
        .flag("pref_show_page_number_key", "reader.number"),
        .flag("always_show_chapter_transition", "reader.next", inverted: true),
        .flag("reader_long_tap", "reader.longTap"),
        .number("reader_navigation_mode_pager", "reader.zones", 0...(TapZones.names.count - 1)),
        .number("reader_navigation_mode_webtoon", "reader.strip.zones", 0...(TapZones.names.count - 1)),
        .choice("reader_tapping_inverted", "reader.invert", inversions),
        .choice("reader_tapping_inverted_webtoon", "reader.strip.invert", inversions),
        .number("pref_image_scale_type_key", "reader.scale", among: PageScale.self),
        .number("pref_zoom_start_key", "reader.zoomStart", among: ZoomStart.self),
        .flag("crop_borders", "reader.crop"),
        .flag("crop_borders_webtoon", "reader.strip.crop"),
        .flag("landscape_zoom", "reader.zoomWide"),
        .flag("navigate_pan", "reader.panWide"),
        .flag("pref_dual_page_split", "reader.split"),
        .flag("pref_dual_page_invert", "reader.splitInvert"),
        .flag("pref_dual_page_rotate", "reader.turnWide"),
        .flag("pref_dual_page_rotate_invert", "reader.turnWideInvert"),
        .flag("pref_dual_page_split_webtoon", "reader.strip.split"),
        .flag("pref_dual_page_invert_webtoon", "reader.strip.splitInvert"),
        .flag("pref_dual_page_rotate_webtoon", "reader.strip.turnWide"),
        .flag("pref_dual_page_rotate_invert_webtoon", "reader.strip.turnWideInvert"),
        .choice("reader_two_page_layout", "reader.twoPages", [
            "NEVER": TwoPages.never.rawValue, "IN_LANDSCAPE": TwoPages.landscape.rawValue, "ALWAYS": TwoPages.always.rawValue,
        ]),
        SettingLink(key: "pref_vertical_navigator") { place in
            place.defaults.string(forKey: "reader.side").map { stored in
                let side = ReadingModes(rawValue: stored)
                return .set(Set(modes.filter { side[$0.value] }.map(\.key)))
            }
        } write: { value, place in
            guard case .set(let names) = value else { return false }
            place.defaults.set(ReadingModes(Set(modes.filter { names.contains($0.key) }.map(\.value))).rawValue, forKey: "reader.side")
            return true
        },
        .flag("pref_vertical_navigator_on_left", "reader.side.left"),
        .number("pref_vertical_navigator_height", "reader.side.height", 65...100),
        .number("webtoon_side_padding", "reader.strip.padding", 0...25),
        .choice("reader_hide_threshold", "reader.strip.hide", [
            "HIGHEST": HideSpeed.highest.rawValue, "HIGH": HideSpeed.high.rawValue, "LOW": HideSpeed.low.rawValue, "LOWEST": HideSpeed.lowest.rawValue,
        ]),
        .flag("pref_enable_double_tap_zoom_webtoon", "reader.strip.doubleTap"),
        .flag("webtoon_disable_zoom_out", "reader.strip.noZoomOut"),
        .flag("pref_custom_brightness_key", "reader.dims"),
        .number("custom_brightness_value", "reader.brightness", -75...100),
        .flag("pref_color_filter_key", "reader.filters"),
        // Android's number is signed, the same four bytes otherwise.
        SettingLink(key: "color_filter_value") { ($0.defaults.object(forKey: "reader.filter") as? Int).map { .int(Int32(truncatingIfNeeded: $0)) } } write: { value, place in
            guard case .int(let color) = value else { return false }
            place.defaults.set(Int(UInt32(bitPattern: color)), forKey: "reader.filter")
            return true
        },
        .number("color_filter_mode", "reader.filterMode", among: FilterMode.self),
        .flag("pref_grayscale", "reader.gray"),
        .flag("pref_inverted_colors", "reader.inverted"),
        .flag("skip_read", ChapterSkips.readKey),
        .flag("skip_filtered", ChapterSkips.filteredKey),
        .flag("skip_dupe", ChapterSkips.copiesKey),
    ] }
}

extension SettingLink {
    fileprivate static func number<Value: RawRepresentable>(_ key: String, _ own: String, among: Value.Type) -> Self where Value.RawValue == Int {
        Self(key: key) { ($0.defaults.object(forKey: own) as? Int).map { .int(Int32(clamping: $0)) } } write: { value, place in
            guard case .int(let n) = value, Value(rawValue: Int(n)) != nil else { return false }
            place.defaults.set(Int(n), forKey: own)
            return true
        }
    }
}
