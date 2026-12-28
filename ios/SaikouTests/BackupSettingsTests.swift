import Foundation
import LocalAuthentication
import SaikouRuntime
import Testing
@testable import Saikou

/// A settings store of its own, gone again afterwards.
private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let name = "backup-tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

private let everyType: [SettingValue] = [
    .int(.min), .int(0), .long(.max), .long(-1), .float(0.1), .float(-2.5), .string(""), .string("First Lantern \"é\""),
    .bool(true), .bool(false), .set([]), .set(["b", "a"]),
]

struct SettingValueTests {
    @Test(arguments: everyType) func survivesTheBackupBytes(_ value: SettingValue) {
        #expect(SettingValue(value.bytes) == value)
    }

    @Test(arguments: everyType) func survivesTheEngineJSON(_ value: SettingValue) throws {
        let sent = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value.json))
        #expect(SettingValue(sent) == value)
    }

    @Test(arguments: [
        JSONValue.null, .int(1), .double(1.5), .object([:]), .object(["byte": .int(1)]),
        .object(["float": .string("many")]), .object(["float": .string("nan")]),
    ])
    func refusesEngineJSONWithoutAUsableType(_ json: JSONValue) {
        #expect(SettingValue(json) == nil)
    }

    @Test func readsNoValueFromBrokenBytes() {
        #expect(SettingValue(Data([1, 2, 3])) == nil)
        #expect(SettingValue(Data()) == nil)
    }

    private let mixed: SettingValues = ["open": .bool(true), "__APP_STATE_last": .int(1), "__PRIVATE_token": .string("s")]

    @Test func aPortableSetLeavesOutAppStateAndSecrets() {
        #expect(mixed.portable(secrets: false) == ["open": .bool(true)])
    }

    @Test func secretsAreKeptOnlyWhenAskedForAndAppStateNever() {
        #expect(mixed.portable(secrets: true) == ["open": .bool(true), "__PRIVATE_token": .string("s")])
    }
}

private let shelves: [Int64: String] = [1: "alpha-key", 2: "beta-key"]

/// A value this app can use, for each link that stores what it is given.
private var samples: SettingValues {
    let numbers = SettingValue.set(["1", "2"])
    var all: SettingValues = [
        "pref_theme_mode_key": .string("DARK"), "pref_app_theme": .string("NORD"),
        "app_date_format": .string(DayText.formats.last!),
        "pref_display_mode_library": .string("LIST"), "pref_library_columns_portrait_key": .int(3),
        "library_sorting_mode": .string("LAST_READ,DESCENDING"), "library_random_sort_seed": .int(42),
        "default_category": .int(2), "pref_library_update_interval_key": .int(24),
        "library_update_restriction": .set(["ac", "network_not_metered"]),
        "library_update_manga_restriction": .set(["manga_started"]),
        "library_update_categories": numbers, "library_update_categories_exclude": numbers,
        "pref_filter_upcoming_included_categories": .string("1,2"), "pref_filter_upcoming_excluded_categories": .string("1,2"),
        "mark_duplicate_read_chapter_read": .set(["new"]),
        "pref_chapter_swipe_start_action": .string("Download"), "pref_chapter_swipe_end_action": .string("Disabled"),
        "pref_filter_updates_included_categories": .string("2"),
        "download_parallel_page_limit": .int(7), "remove_after_read_slots": .int(2), "remove_exclude_categories": numbers,
        "download_new_categories": numbers, "download_new_categories_exclude": numbers, "auto_download_while_reading": .int(3),
        "source_languages": .set(["en", "ja"]), "hidden_catalogues": .set(["11"]), "pinned_catalogues": .set(["12", "13"]),
        "pref_display_mode_catalogue": .string("COMFORTABLE_GRID"), "pref_migration_sorting": .string("TOTAL"),
        "pref_migration_direction": .string("DESCENDING"), "migration_flags": .int(5), "migration_sources": .string("12,34"),
        "pref_auto_update_manga_on_mark_read": .string("ASK"), "secure_screen_v2": .string("ALWAYS"),
        "backup_interval": .int(48),
        "pref_default_reading_mode_key": .int(Int32(ReadingMode.allCases.last!.flags)),
        "pref_default_orientation_type_key": .int(Int32(Rotation.allCases.last!.rawValue)),
        "pref_reader_theme_key": .int(Int32(ReaderBackground.allCases.last!.rawValue)),
        "pref_double_tap_anim_speed": .int(250), "reader_navigation_mode_pager": .int(1),
        "reader_navigation_mode_webtoon": .int(2), "reader_tapping_inverted": .string("BOTH"),
        "reader_tapping_inverted_webtoon": .string("VERTICAL"), "pref_image_scale_type_key": .int(2),
        "pref_zoom_start_key": .int(2), "webtoon_side_padding": .int(10), "reader_hide_threshold": .string("HIGH"),
        "custom_brightness_value": .int(-30), "color_filter_value": .int(-16777216), "color_filter_mode": .int(1),
        "reader_two_page_layout": .string("ALWAYS"), "pref_vertical_navigator": .set(["LEFT_TO_RIGHT", "WEBTOON"]),
        "pref_vertical_navigator_height": .int(80),
    ]
    for key in ["pref_filter_library_downloaded_v2", "pref_filter_library_unread_v2", "pref_filter_library_started_v2",
                "pref_filter_library_bookmarked_v2", "pref_filter_library_completed_v2",
                "pref_filter_library_interval_custom_v2", "pref_filter_updates_unread",
                "pref_filter_updates_started", "pref_filter_updates_downloaded", "pref_filter_updates_bookmarked"] {
        all[key] = .string("ENABLED_NOT")
    }
    for key in ["pref_theme_dark_amoled_key", "relative_time_v2", "display_download_badge", "display_unread_badge",
                "display_local_badge", "display_language_badge", "display_continue_reading_button", "display_category_tabs",
                "display_number_of_items", "auto_update_metadata", "pref_history_hide_nsfw", "pref_download_only_over_wifi_key",
                "pref_remove_after_marked_as_read_key", "pref_remove_bookmarked", "download_new",
                "download_new_unread_chapters_only", "show_nsfw_source", "browse_hide_in_library_items",
                "migration_deep_search", "migration_prioritize_by_chapters", "migration_hide_unmatched",
                "migration_hide_without_updates", "pref_auto_update_manga_sync_key", "hide_notification_content",
                "pref_show_reading_mode", "reader_navigation_overlay_on_start", "reader_navigation_overlay_new_user",
                "pref_enable_transitions_key", "fullscreen", "cutout_short", "pref_keep_screen_on_key",
                "pref_show_page_number_key", "always_show_chapter_transition", "reader_long_tap", "crop_borders",
                "crop_borders_webtoon", "landscape_zoom", "navigate_pan", "pref_enable_double_tap_zoom_webtoon",
                "webtoon_disable_zoom_out", "pref_custom_brightness_key", "pref_color_filter_key", "pref_grayscale",
                "pref_inverted_colors", "skip_read", "skip_filtered", "skip_dupe", "pref_dual_page_split",
                "pref_dual_page_invert", "pref_dual_page_rotate", "pref_dual_page_rotate_invert",
                "pref_dual_page_split_webtoon", "pref_dual_page_invert_webtoon", "pref_dual_page_rotate_webtoon",
                "pref_dual_page_rotate_invert_webtoon", "pref_vertical_navigator_on_left"] {
        all[key] = .bool(true)
    }
    return all
}

/// The account says how it scores, and the app lock needs a passcode on the device.
private let notWritten: Set = ["anilist_score_type", "mangabaka_score_type", "use_biometric_lock"]

struct AndroidSettingsTests {
    private func place(_ defaults: UserDefaults) -> SettingPlace { SettingPlace(defaults: defaults, categories: shelves) }

    @Test func linkKeysAreUniqueAndEachHasASample() {
        let keys = AndroidSettings.links.map(\.key)
        #expect(Set(keys).count == keys.count)
        #expect(Set(keys).subtracting(notWritten) == Set(samples.keys))
    }

    @Test func everyLinkReadsBackWhatItWrote() {
        for link in AndroidSettings.links where !notWritten.contains(link.key) {
            guard let value = samples[link.key] else { continue }
            withDefaults { defaults in
                #expect(link.write(value, place(defaults)), "\(link.key) refused its sample")
                #expect(link.read(place(defaults)) == value, "\(link.key)")
            }
        }
    }

    @Test func booleansReadBackOffAsWellAsOn() {
        for link in AndroidSettings.links where samples[link.key] == .bool(true) {
            withDefaults { defaults in
                #expect(link.write(.bool(false), place(defaults)))
                #expect(link.read(place(defaults)) == .bool(false), "\(link.key)")
            }
        }
    }

    @Test func aLinkRefusesAValueOfAnotherType() {
        for link in AndroidSettings.links where !notWritten.isSuperset(of: [link.key]) {
            withDefaults { defaults in
                #expect(!link.write(.long(1), place(defaults)), "\(link.key)")
                #expect(!link.chosen(place(defaults)) || link.read(place(defaults)) == nil, "\(link.key)")
            }
        }
    }

    @Test func theScoreTypeOfAnAccountIsExported() {
        withDefaults { defaults in
            defaults.set("POINT_10", forKey: Service.anilist.key + ".scale")
            defaults.set("5", forKey: Service.mangabaka.key + ".scale")
            let values = AndroidSettings.read(place(defaults))
            #expect(values["anilist_score_type"] == .string("POINT_10"))
            #expect(values["mangabaka_score_type"] == .string("STEP_5"))
        }
    }

    @Test func nothingChosenHereExportsNothing() {
        withDefaults { #expect(AndroidSettings.read(place($0)) == [:]) }
    }

    @Test func unknownSettingsAreKeptAndExportedAgain() {
        withDefaults { defaults in
            let values: SettingValues = ["tablet_ui_mode": .string("NEVER"), "lock_app_after": .int(2)]
            let outcome = AndroidSettings.restore(values, to: place(defaults))
            #expect(outcome == AndroidSettings.Outcome(applied: 0, kept: 2, refused: []))
            #expect(AndroidSettings.read(place(defaults)) == values)
        }
    }

    @Test func secretsAppStateAndRepositoriesAreNeitherAppliedNorKept() {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore([
                "__PRIVATE_token": .string("s"), "__APP_STATE_x": .bool(true), "extension_repos": .set(["https://example.org"]),
                "pref_filter_updates_excluded_categories": .string("1"),
            ], to: place(defaults))
            #expect(outcome == AndroidSettings.Outcome())
            #expect(AndroidSettings.kept(defaults) == [:])
        }
    }

    @Test func aRefusedValueIsNamedAndKept() {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore(["pref_app_theme": .string("MONET")], to: place(defaults))
            #expect(outcome.refused == ["pref_app_theme"] && outcome.applied == 0)
            #expect(AndroidSettings.read(place(defaults)) == ["pref_app_theme": .string("MONET")])
        }
    }

    @Test func aRefusedCategorySettingIsNamedButNotKept() {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore(["default_category": .int(9), "library_update_categories": .set(["9"])],
                                                  to: place(defaults))
            #expect(outcome.refused == ["default_category", "library_update_categories"])
            #expect(AndroidSettings.kept(defaults) == [:])
            #expect(AndroidSettings.read(place(defaults)) == [:])
        }
    }

    @Test func aChoiceMadeHereWinsOverTheKeptValue() {
        withDefaults { defaults in
            _ = AndroidSettings.restore(["pref_app_theme": .string("MONET")], to: place(defaults))
            defaults.set("Nord", forKey: "appTheme")
            #expect(AndroidSettings.read(place(defaults))["pref_app_theme"] == .string("NORD"))
        }
    }

    @Test func aLaterUsableValueReplacesTheKeptOne() {
        withDefaults { defaults in
            _ = AndroidSettings.restore(["pref_app_theme": .string("MONET")], to: place(defaults))
            _ = AndroidSettings.restore(["pref_app_theme": .string("TAKO")], to: place(defaults))
            #expect(AndroidSettings.kept(defaults) == [:])
        }
    }

    /// Incognito-only hiding has no counterpart here.
    @Test(arguments: [Bool?.none, true, false])
    func incognitoOnlyHidingIsRefusedAndExportedUntilHidingIsChangedHere(_ before: Bool?) {
        withDefaults { defaults in
            if let before { defaults.set(before, forKey: "privacy.hide") }
            let value = SettingValue.string("INCOGNITO")
            let outcome = AndroidSettings.restore(["secure_screen_v2": value], to: place(defaults))
            #expect(outcome == AndroidSettings.Outcome(applied: 0, kept: 0, refused: ["secure_screen_v2"]))
            #expect(defaults.object(forKey: "privacy.hide") as? Bool == before)
            #expect(AndroidSettings.read(place(defaults))["secure_screen_v2"] == value)
            #expect(AndroidSettings.read(place(defaults))["secure_screen_v2"] == value)
            let changed = !(before ?? false)
            defaults.set(changed, forKey: "privacy.hide")
            #expect(AndroidSettings.read(place(defaults))["secure_screen_v2"] == .string(changed ? "ALWAYS" : "NEVER"))
        }
    }

    @Test func aFileDoesNotTakeOffALockThatIsOn() {
        withDefaults { defaults in
            defaults.set(true, forKey: "privacy.lock")
            let outcome = AndroidSettings.restore(["use_biometric_lock": .bool(false)], to: place(defaults))
            #expect(outcome == AndroidSettings.Outcome(applied: 0, kept: 0, refused: ["use_biometric_lock"]))
            #expect(defaults.bool(forKey: "privacy.lock"))
            #expect(AndroidSettings.read(place(defaults))["use_biometric_lock"] == .bool(true))
        }
    }

    @Test(arguments: [Bool?.none, false])
    func noLockIsAppliedWhereNoneIsOn(_ before: Bool?) {
        withDefaults { defaults in
            if let before { defaults.set(before, forKey: "privacy.lock") }
            let outcome = AndroidSettings.restore(["use_biometric_lock": .bool(false)], to: place(defaults))
            #expect(outcome == AndroidSettings.Outcome(applied: 1, kept: 0, refused: []))
            #expect(defaults.object(forKey: "privacy.lock") as? Bool == false)
        }
    }

    /// Whether the simulator has a passcode differs, and decides what turning the lock on does.
    @Test(arguments: [false, true])
    func aFileTurnsTheLockOnOnlyWithAPasscode(_ on: Bool) {
        withDefaults { defaults in
            if on { defaults.set(true, forKey: "privacy.lock") }
            let passcode = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
            let outcome = AndroidSettings.restore(["use_biometric_lock": .bool(true)], to: place(defaults))
            #expect(outcome.applied == (passcode ? 1 : 0))
            #expect(outcome.refused == (passcode ? [] : ["use_biometric_lock"]))
            #expect(defaults.bool(forKey: "privacy.lock") == (passcode || on))
        }
    }

    /// Android can sort by tracker score, which this app cannot. Another setting of the same group
    /// being applied stores the whole group, whose own sort then hides the kept one.
    @Test func aRefusedSortSurvivesOtherLibrarySettingsBeingApplied() {
        withDefaults { defaults in
            let sort = SettingValue.string("TRACKER_MEAN,ASCENDING")
            let outcome = AndroidSettings.restore(["library_sorting_mode": sort, "pref_display_mode_library": .string("LIST")],
                                                  to: place(defaults))
            #expect(outcome.refused == ["library_sorting_mode"])
            #expect(AndroidSettings.read(place(defaults))["library_sorting_mode"] == sort)
            var display = LibraryDisplay.load(from: defaults)
            display.sort = .unread
            display.save(to: defaults)
            #expect(AndroidSettings.read(place(defaults))["library_sorting_mode"] == .string("UNREAD_COUNT,ASCENDING"))
        }
    }

    @Test func tooManyUnknownSettingsAreNotStored() {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore(["unknown": .string(String(repeating: "x", count: 300_000))], to: place(defaults))
            #expect(outcome.kept == 0)
            #expect(AndroidSettings.kept(defaults) == [:])
        }
    }

    @Test func categoryNumberZeroStandsForNoCategory() {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore(["default_category": .int(0), "remove_exclude_categories": .set(["0", "2"])],
                                                  to: place(defaults))
            #expect(outcome.applied == 2)
            #expect(defaults.string(forKey: NewTitles.key) == NewTitles.none)
            #expect(DownloadRules.load(from: defaults).keep == [NewTitles.none, "beta-key"])
            #expect(AndroidSettings.read(place(defaults))["remove_exclude_categories"] == .set(["0", "2"]))
        }
    }

    @Test func defaultCategoryMinusOneAsksEveryTime() {
        withDefaults { defaults in
            _ = AndroidSettings.restore(["default_category": .int(-1)], to: place(defaults))
            #expect(defaults.string(forKey: NewTitles.key) == NewTitles.ask)
            #expect(AndroidSettings.read(place(defaults))["default_category"] == .int(-1))
        }
    }

    @Test func unknownCategoryNumbersAreLeftOutAndTheRestAreAddedToTheChosenOnes() {
        withDefaults { defaults in
            var rules = UpdateRules()
            rules.categories.include = ["alpha-key"]
            rules.save(to: defaults)
            _ = AndroidSettings.restore(["library_update_categories": .set(["2", "77", "x"])], to: place(defaults))
            #expect(UpdateRules.load(from: defaults).categories.include == ["alpha-key", "beta-key"])
        }
    }

    @Test func anEmptyCategorySetIsAcceptedAndRemovesNothing() {
        withDefaults { defaults in
            var rules = DownloadRules()
            rules.keep = ["alpha-key"]
            rules.save(to: defaults)
            let outcome = AndroidSettings.restore(["remove_exclude_categories": .set([])], to: place(defaults))
            #expect(outcome.applied == 1 && outcome.refused == [])
            #expect(DownloadRules.load(from: defaults).keep == ["alpha-key"])
        }
    }

    @Test func aRestoredExclusionLeavesTheIncludedCategories() {
        withDefaults { defaults in
            var rules = DownloadRules()
            rules.categories.include = ["alpha-key", "beta-key"]
            rules.save(to: defaults)
            _ = AndroidSettings.restore(["download_new_categories_exclude": .set(["1"])], to: place(defaults))
            let after = DownloadRules.load(from: defaults).categories
            #expect(after.include == ["beta-key"] && after.exclude == ["alpha-key"])
        }
    }

    @Test func theUpcomingCategoriesAreRestoredAndExportedByNumber() {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore([
                "pref_filter_upcoming_included_categories": .string("1"),
                "pref_filter_upcoming_excluded_categories": .string("0,2"),
            ], to: place(defaults))
            #expect(outcome == AndroidSettings.Outcome(applied: 2))
            #expect(UpcomingRules.load(from: defaults).categories
                == CategoryRule(include: ["alpha-key"], exclude: [NewTitles.none, "beta-key"]))
            #expect(AndroidSettings.read(place(defaults))["pref_filter_upcoming_included_categories"] == .string("1"))
            #expect(AndroidSettings.read(place(defaults))["pref_filter_upcoming_excluded_categories"] == .string("0,2"))
        }
    }

    private static let upcoming = ["pref_filter_upcoming_included_categories", "pref_filter_upcoming_excluded_categories"]

    /// Restores one upcoming list over a filter that already holds a category on each side.
    private func restoredUpcoming(_ key: String, _ value: SettingValue,
                                  _ check: (AndroidSettings.Outcome, CategoryRule, CategoryRule) -> Void) {
        withDefaults { defaults in
            var rules = UpcomingRules()
            rules.categories = CategoryRule(include: ["alpha-key"], exclude: ["beta-key"])
            rules.save(to: defaults)
            let outcome = AndroidSettings.restore([key: value], to: place(defaults))
            check(outcome, rules.categories, UpcomingRules.load(from: defaults).categories)
        }
    }

    @Test(arguments: upcoming)
    func anUpcomingListGivenAsASetIsRefused(_ key: String) {
        restoredUpcoming(key, .set(["1"])) { outcome, before, after in
            #expect(outcome == AndroidSettings.Outcome(refused: [key]))
            #expect(after == before)
        }
    }

    @Test(arguments: upcoming, ["9", "77,88", "alpha", " "])
    func anUpcomingTextWithoutAKnownCategoryIsRefused(_ key: String, _ text: String) {
        restoredUpcoming(key, .string(text)) { outcome, before, after in
            #expect(outcome == AndroidSettings.Outcome(refused: [key]))
            #expect(after == before)
        }
    }

    @Test(arguments: upcoming)
    func anEmptyUpcomingTextIsTakenAndChangesNothing(_ key: String) {
        restoredUpcoming(key, .string("")) { outcome, before, after in
            #expect(outcome == AndroidSettings.Outcome(applied: 1))
            #expect(after == before)
        }
    }

    @Test(arguments: upcoming)
    func zeroInAnUpcomingTextIsTheTitlesWithoutACategory(_ key: String) {
        restoredUpcoming(key, .string("0")) { outcome, _, after in
            #expect(outcome == AndroidSettings.Outcome(applied: 1))
            #expect((key == Self.upcoming[0] ? after.include : after.exclude).contains(NewTitles.none))
        }
    }

    @Test(arguments: upcoming)
    func anUpcomingTextListsItsNumbersInOrder(_ key: String) {
        withDefaults { defaults in
            let numbers: [Int64] = [2, 9, 10, 11, 100]
            let many = SettingPlace(defaults: defaults,
                                    categories: Dictionary(uniqueKeysWithValues: numbers.map { ($0, "key-\($0)") }))
            var rules = UpcomingRules()
            let chosen = Set(numbers.map { "key-\($0)" } + [NewTitles.none])
            if key == Self.upcoming[0] { rules.categories.include = chosen } else { rules.categories.exclude = chosen }
            rules.save(to: defaults)
            #expect(AndroidSettings.read(many)[key] == .string("0,2,9,10,11,100"))
        }
    }

    @Test(arguments: upcoming)
    func anUpcomingListWithNothingChosenIsAnEmptyText(_ key: String) {
        withDefaults { defaults in
            UpcomingRules().save(to: defaults)
            #expect(AndroidSettings.read(place(defaults))[key] == .string(""))
        }
    }

    @Test func restoringHiddenLanguagesByListResetsTheHiddenOnes() {
        withDefaults { defaults in
            var sources = SourcePreferences()
            sources.hiddenLanguages = ["fr"]
            sources.save(to: defaults)
            _ = AndroidSettings.restore(["source_languages": .set(["en", "fr"])], to: place(defaults))
            let after = SourcePreferences.load(from: defaults)
            #expect(after.languages == ["en", "fr"] && after.hiddenLanguages == [])
        }
    }

    @Test func librarySortIsStoredAsTypeAndDirection() {
        withDefaults { defaults in
            LibraryDisplay(sort: .fetched, descending: false).save(to: defaults)
            #expect(AndroidSettings.read(place(defaults))["library_sorting_mode"] == .string("CHAPTER_FETCH_DATE,ASCENDING"))
            for bad in ["LAST_READ", "TRACKER_MEAN,ASCENDING", ""] {
                #expect(AndroidSettings.restore(["library_sorting_mode": .string(bad)], to: place(defaults)).refused
                    == ["library_sorting_mode"])
            }
        }
    }

    @Test func aColorFilterKeepsItsBytesThroughAndroidsSignedNumber() {
        withDefaults { defaults in
            defaults.set(0x8000_00FF, forKey: "reader.filter")
            #expect(AndroidSettings.read(place(defaults))["color_filter_value"] == .int(Int32(bitPattern: 0x8000_00FF)))
            _ = AndroidSettings.restore(["color_filter_value": .int(-1)], to: place(defaults))
            #expect(defaults.integer(forKey: "reader.filter") == 0xFFFF_FFFF)
        }
    }

    @Test func everyReadingModeGoesOutUnderAndroidsNameAndComesBack() {
        withDefaults { defaults in
            let names: Set = ["LEFT_TO_RIGHT", "RIGHT_TO_LEFT", "VERTICAL", "WEBTOON", "CONTINUOUS_VERTICAL"]
            defaults.set(ReadingModes(Set(ReadingMode.allCases)).rawValue, forKey: "reader.side")
            #expect(AndroidSettings.read(place(defaults))["pref_vertical_navigator"] == .set(names))
            _ = AndroidSettings.restore(["pref_vertical_navigator": .set([])], to: place(defaults))
            #expect(ReadingModes(rawValue: defaults.string(forKey: "reader.side") ?? "missing") == ReadingModes())
            _ = AndroidSettings.restore(["pref_vertical_navigator": .set(names)], to: place(defaults))
            #expect(ReadingModes(rawValue: defaults.string(forKey: "reader.side") ?? "") == ReadingModes(Set(ReadingMode.allCases)))
        }
    }

    @Test(arguments: [("reader_two_page_layout", SettingValue.string("SOMETIMES"), "reader.twoPages"),
                      ("pref_vertical_navigator_height", .int(50), "reader.side.height")])
    func aPageLayoutOrHeightOutsideTheChoicesIsRefused(key: String, value: SettingValue, own: String) {
        withDefaults { defaults in
            let outcome = AndroidSettings.restore([key: value], to: place(defaults))
            #expect(outcome.refused == [key] && outcome.applied == 0)
            #expect(defaults.object(forKey: own) == nil)
        }
    }

    @Test func theTwoPageSwitchAndTheShiftedTitlesStayOnThisDevice() {
        withDefaults { defaults in
            defaults.set(true, forKey: Experiments.twoPages)
            defaults.set("alpha", forKey: "reader.twoPagesShifted")
            #expect(AndroidSettings.read(place(defaults)) == [:])
        }
    }

    @Test func theFileCrossesTheSwipesAndRenamesSettings() {
        let app: SettingValues = [
            "pref_chapter_swipe_start_action": .string("Download"), "pref_chapter_swipe_end_action": .string("ToggleRead"),
            "pref_filter_library_interval_custom_v2": .int(1), "migration_flags": .int(1),
            "saikou_save_chapter_as_cbz": .bool(false),
        ]
        let file = AndroidSettings.file(app)
        #expect(file == [
            "pref_chapter_swipe_start_action": .string("ToggleRead"), "pref_chapter_swipe_end_action": .string("Download"),
            "pref_filter_library_interval_custom": .int(1),
            "migration_flags": .int(1 ^ Int32(MigrationFlags.downloads.rawValue)),
            "saikou_save_chapter_as_cbz": .bool(false), "save_chapter_as_cbz": .bool(false),
        ])
        #expect(AndroidSettings.app(file) == app)
    }

    @Test func aSwipeChosenOnOneSideOnlyMovesToTheOtherName() {
        let file = AndroidSettings.file(["pref_chapter_swipe_start_action": .string("Download")])
        #expect(file == ["pref_chapter_swipe_end_action": .string("Download")])
    }

    @Test func anotherAppsCBZSettingGivesWayToThisOnes() {
        #expect(AndroidSettings.app(["save_chapter_as_cbz": .bool(true)]) == ["saikou_save_chapter_as_cbz": .bool(true)])
        #expect(AndroidSettings.app(["save_chapter_as_cbz": .bool(true), "saikou_save_chapter_as_cbz": .bool(false)])
            == ["saikou_save_chapter_as_cbz": .bool(false)])
    }
}
