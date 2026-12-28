import XCTest

final class NavigationTests: XCTestCase {
    @MainActor
    func testExtensionSearch() throws {
        guard let query = ProcessInfo.processInfo.environment["SAIKOU_UI_EXTENSION_QUERY"],
              let name = ProcessInfo.processInfo.environment["SAIKOU_UI_EXTENSION_NAME"] else {
            throw XCTSkip("Set a query and the matching available extension in the simulator’s cached catalog.")
        }
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        func tap(_ name: String) {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15), name)
            button.tap()
        }
        tap("tab.Browse")
        tap("Extensions")
        XCTAssertTrue(app.buttons["Extensions menu"].waitForExistence(timeout: 15))
        tap("Search")
        let field = app.textFields["Search extensions"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(query)
        XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 10))
        tap("Clear")
        field.typeText("nothing.matches.this.query")
        XCTAssertTrue(app.staticTexts["No results found"].waitForExistence(timeout: 5))
        tap("Close search")
        XCTAssertTrue(app.buttons["Extensions menu"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testUpdatesWithMissingSource() throws {
        guard ProcessInfo.processInfo.environment["SAIKOU_UI_MISSING_SOURCE"] == "1" else {
            throw XCTSkip("Requires a test library with an uninstalled source.")
        }
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        let tab = app.buttons["tab.Updates"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let refresh = app.buttons["Update library"]
        XCTAssertTrue(refresh.wait(for: \.isEnabled, toEqual: true, timeout: 30))
        refresh.tap()
        let details = app.buttons["Details"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        XCTAssertTrue(refresh.isEnabled)
        details.tap()
        let manage = app.buttons["Manage extensions"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        XCTAssertTrue(app.buttons["Extension repositories"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testRestoreExtensionChoices() throws {
        guard ProcessInfo.processInfo.environment["SAIKOU_UI_RESTORE_CATALOG"] == "1" else {
            throw XCTSkip("Requires a saved automatic backup with a new catalog and missing sources.")
        }
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        for name in ["tab.More", "Data and storage", "Automatic backups"] {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), name)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        XCTAssertTrue(app.buttons["Restore backup"].waitForExistence(timeout: 15))
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Automatic backup, ")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        if !saved.isHittable { app.swipeUp() }
        saved.tap()
        XCTAssertTrue(app.alerts.buttons["Restore"].waitForExistence(timeout: 5))
        app.alerts.buttons["Restore"].tap()
        // The check card offers the choice before anything changes.
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        // The tab is called Restore too, so the preview's button is the second one.
        let restore = app.buttons.matching(identifier: "Restore")
        let offered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: restore)
        XCTAssertEqual(XCTWaiter().wait(for: [offered], timeout: 5), .completed)
        if !cancel.isHittable { app.swipeUp() }
        cancel.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"), object: restore)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 5), .completed)
    }

    @MainActor
    func testLibraryTools() throws {
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false
        let more = app.buttons["tab.More"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        func open(_ name: String) {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), name)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        func back() {
            if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
            else { open("Back") }
        }
        open("Backup")
        XCTAssertTrue(app.buttons["Create backup"].waitForExistence(timeout: 5))
        open("Restore")
        XCTAssertTrue(app.buttons["Restore backup"].waitForExistence(timeout: 5))
        back()
        open("Settings")
        open("Sync")
        XCTAssertTrue(app.buttons["Download changes"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["WebDAV"].tap()
        XCTAssertTrue(app.textFields["HTTPS folder URL"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["Google Drive"].tap()
        back()
        open("Tracking")
        XCTAssertTrue(app.staticTexts["AniList"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLibraryDisplayAndAppearance() throws {
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false
        func tap(_ name: String) {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), name)
            item.tap()
        }
        tap("Library settings")
        tap("Display")
        XCTAssertTrue(app.buttons["Comfortable grid"].waitForExistence(timeout: 5))
        app.closeSheet()
        tap("tab.More")
        app.swipeUp()
        tap("Settings")
        tap("Appearance")
        XCTAssertTrue(app.buttons["Saikou"].waitForExistence(timeout: 5))
        tap("Back")
        tap("Back")
        tap("tab.Browse")
        XCTAssertTrue(app.buttons["Sources"].waitForExistence(timeout: 5))
        tap("Extensions")
        XCTAssertTrue(app.buttons["Extensions menu"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testNavigationScreens() {
        let app = XCUIApplication()
        app.launch()
        continueAfterFailure = false
        func tap(_ name: String) {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), name)
            if !item.isHittable { app.swipeUp() }
            item.tap()
        }
        func shot(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        tap("tab.Updates")
        shot("Updates")
        tap("Filter updates")
        XCTAssertTrue(app.buttons["Bookmarked"].waitForExistence(timeout: 5))
        app.closeSheet()
        tap("Upcoming")
        shot("Upcoming")
        tap("Back")
        tap("tab.History")
        shot("History")
        tap("tab.Browse")
        shot("Browse")
        tap("Global search")
        tap("Back")
        tap("Migrate")
        XCTAssertTrue(app.buttons["Migrate"].isSelected)
        XCTAssertTrue(app.buttons["Filter sources"].waitForNonExistence(timeout: 5))
        shot("Migrate")
        tap("tab.More")
        shot("More")
        for name in ["Categories", "Statistics", "Data and storage", "Backup", "Settings"] {
            tap(name)
            shot(name)
            tap("Back")
        }
    }

    @MainActor
    func testOfflineReader() throws {
        guard let title = ProcessInfo.processInfo.environment["SAIKOU_UI_TITLE"] else {
            throw XCTSkip("Set SAIKOU_UI_TITLE to an offline title in a test library.")
        }
        let app = XCUIApplication()
        continueAfterFailure = false
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func tap(_ name: String) {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 12), name)
            item.tap()
        }
        app.launch()
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 15))
        capture("Library")
        tap(title)
        XCTAssertTrue(app.buttons["reader.resume"].waitForExistence(timeout: 10))
        capture("Details")
        tap("Chapter settings")
        tap("Unread")
        capture("Chapter filters")
        tap("Sort")
        tap("Chapter number")
        capture("Chapter sort")
        tap("Display")
        capture("Chapter display")
        app.closeSheet()
        // Holding the heart of a title in the library opens its categories.
        app.buttons["In library"].press(forDuration: 1)
        XCTAssertTrue(app.staticTexts["Set categories"].waitForExistence(timeout: 5))
        tap("Cancel")
        tap("reader.resume")
        // The reader opens with its menu hidden: a tap in the middle of the page shows it.
        XCTAssertTrue(app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Page ")).firstMatch.waitForExistence(timeout: 10))
        capture("Reader")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        tap("Reader settings")
        tap("General")
        XCTAssertTrue(app.buttons["Show page number"].waitForExistence(timeout: 5))
        app.closeSheet()
        tap("Close")
        tap("Back")
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLibraryLayouts() throws {
        guard let title = ProcessInfo.processInfo.environment["SAIKOU_UI_TITLE"],
              let category = ProcessInfo.processInfo.environment["SAIKOU_UI_CATEGORY"] else {
            throw XCTSkip("Set SAIKOU_UI_TITLE and SAIKOU_UI_CATEGORY for the simulator test library.")
        }
        let app = XCUIApplication()
        continueAfterFailure = false
        func tap(_ name: String) {
            let item = app.buttons[name].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), name)
            item.tap()
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        app.launch()
        tap("Default")
        let first = app.buttons[title].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        app.swipeLeft()
        XCTAssertTrue(app.buttons[category].firstMatch.isSelected)
        tap("Default")
        for layout in ["Comfortable grid", "Cover only grid", "List", "Compact grid"] {
            tap("Library settings")
            tap("Display")
            tap(layout)
            app.closeSheet()
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            capture(layout)
        }
        tap("tab.Updates")
        XCTAssertTrue(app.buttons["Update library"].waitForExistence(timeout: 5))
        capture("Updates")
        tap("tab.History")
        XCTAssertTrue(app.buttons["Open entry"].firstMatch.waitForExistence(timeout: 5))
        capture("History")
        tap("tab.More")
        capture("More")
        app.swipeUp()
        tap("Settings")
        capture("Settings")
        tap("Appearance")
        tap("Nord")
        capture("Themes")
        tap("Back")
        tap("Back")
        tap("tab.Library")
        capture("Nord")
        tap("tab.More")
        app.swipeUp()
        tap("Settings")
        tap("Appearance")
        tap("Saikou")
    }
}

extension XCUIApplication {
    /// The sheets of options have no button to close them: they go down with a drag, or a tap above.
    @MainActor func closeSheet() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        Thread.sleep(forTimeInterval: 0.6)
    }
}
