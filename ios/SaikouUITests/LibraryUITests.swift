import XCTest

/// Adding to the library and removing from it on a title's page. Runs on the titles `LibrarySeed` and
/// `ReaderSeed` write, on a simulator kept for tests. Seed before each run: a removed title keeps its
/// categories, so they would start ticked.
final class LibraryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["SAIKOU_UI_READER"] == "1" else {
            throw XCTSkip("Seed a test simulator with LibrarySeed and ReaderSeed, then set SAIKOU_UI_READER.")
        }
        continueAfterFailure = false
    }

    @MainActor private func launch() {
        app = XCUIApplication()
        // Always ask for categories, and show titles that have no downloads.
        app.launchArguments = ["-defaultCategory", "", "-downloadedOnly", "NO"]
        app.launch()
    }

    @MainActor private func tap(_ name: String) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12), name)
        button.tap()
    }

    @MainActor private func shows(_ element: XCUIElement, _ message: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), message)
    }

    @MainActor func testAddAndRemoveATitle() {
        launch()
        tap("tab.History")
        tap("Open entry")
        tap("Add to library")
        shows(app.staticTexts["Possible duplicates"], "no question about duplicates")
        tap("Add anyway")
        shows(app.staticTexts["Set categories"], "no question about categories")
        tap("Finished")
        tap("OK")
        let saved = app.buttons["In library"]
        shows(saved, "not added")

        saved.press(forDuration: 1)
        shows(app.staticTexts["Set categories"], "holding did not open the categories")
        XCTAssertEqual(app.buttons["Finished"].value as? String, "Selected")
        XCTAssertEqual(app.buttons["Reading"].value as? String, "Unselected")
        tap("Cancel")

        saved.tap()
        let question = app.alerts["Are you sure?"]
        shows(question, "removing did not ask")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        shows(saved, "Cancel removed the title")

        saved.tap()
        shows(question, "removing did not ask again")
        question.buttons["Remove"].tap()
        shows(app.buttons["Add to library"], "not removed")
        XCTAssertFalse(saved.exists)
    }

    @MainActor func testRemovingAnImportedComicAsksFirst() {
        launch()
        tap("Reader Test Comic")
        tap("In library")
        let question = app.alerts["Remove this comic?"]
        shows(question, "removing did not ask")
        question.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        shows(app.buttons["In library"], "Cancel removed the comic")
    }
}
