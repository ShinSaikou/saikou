import XCTest

/// Turns pages in the real reader and checks the page on screen. Runs on the series `ReaderSeed`
/// writes, on a simulator kept for tests. Seed before each run: progress is kept between tests.
final class ReaderTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["SAIKOU_UI_READER"] == "1" else {
            throw XCTSkip("Seed a test simulator with ReaderSeed, then set SAIKOU_UI_READER.")
        }
        continueAfterFailure = true
    }

    /// The chapter and page (from 1) drawn at `height` of the screen, or nil while nothing readable is.
    @MainActor private func shown(at height: CGFloat = 0.5) -> [Int]? {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return nil }
        // The page is centered and fitted, so its left and right edges follow from the screen's shape.
        let (w, h) = (CGFloat(image.width), CGFloat(image.height))
        let wide = min(w, h / 1.5)
        guard let context = CGContext(data: nil, width: 10, height: 1, bitsPerComponent: 8, bytesPerRow: 10,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let row = image.cropping(to: CGRect(x: (w - wide) / 2, y: h * height, width: wide, height: 4)) else { return nil }
        context.interpolationQuality = .none
        context.draw(row, in: CGRect(x: 0, y: 0, width: 10, height: 1))
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        guard (0..<10).allSatisfy({ pixels[$0] < 40 || pixels[$0] > 215 }) else { return nil }
        let code = (0..<10).reduce(0) { $0 << 1 | (pixels[$1] > 128 ? 1 : 0) }
        return code < 32 || code % 32 > 7 ? nil : [code / 32, code % 32 + 1]
    }

    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func expect(_ chapter: Int, _ page: Int, _ step: String) {
        var last: [Int]?
        for _ in 0..<12 {
            last = shown()
            if last == [chapter, page] { return }
            usleep(150_000)
        }
        capture(step)
        XCTFail("\(step): expected chapter \(chapter) page \(page), screen shows \(last.map(String.init(describing:)) ?? "no page")")
    }

    /// Starts the app. `settings` are the app's stored ones, by key, over what a test needs to see the
    /// pages as they are: a simulator may have others left on by hand.
    @MainActor private func launch(_ settings: [String: String] = [:]) {
        let plain = ["mode": "Right to left", "reader.sawZones": "YES", "reader.showZones": "NO", "reader.background": "1",
                     "reader.dims": "NO", "reader.filters": "NO", "reader.gray": "NO", "reader.inverted": "NO"]
        app = XCUIApplication()
        app.launchArguments = plain.merging(settings) { $1 }.flatMap { ["-" + $0, $1] }
        app.launch()
    }

    /// Opens a chapter. The reader comes up with its menu hidden.
    @MainActor private func open(_ chapter: Int, _ settings: [String: String] = [:]) {
        launch(settings)
        let title = app.buttons["Reader Test Series"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        title.tap()
        openRow(chapter)
    }

    @MainActor private func waitForPage(of chapter: Int) {
        for _ in 0..<40 {
            if shown()?.first == chapter { return }
            usleep(250_000)
        }
        capture("No page of chapter \(chapter)")
        XCTFail("chapter \(chapter) is not on screen")
    }

    @MainActor private func openRow(_ chapter: Int) {
        let name = String(format: "Chapter %02d", chapter)
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(app.buttons["reader.resume"].waitForExistence(timeout: 10))
        for _ in 0..<6 where !(row.exists && row.isHittable && row.frame.maxY < app.frame.maxY - 120) { app.swipeUp(velocity: .slow) }
        row.tap()
        waitForPage(of: chapter)
    }

    @MainActor private func tap(_ x: CGFloat, _ y: CGFloat = 0.5) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    /// A comic archive and a PDF, which the app reads page by page out of one file.
    @MainActor func testFilesBackAndForth() {
        for (title, chapter) in [("Reader Test Comic", 17), ("Reader Test PDF", 18)] {
            launch()
            let row = app.buttons[title].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            row.tap()
            let start = app.buttons["reader.resume"].firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            start.tap()
            expect(chapter, 1, "open \(title)")
            for page in 2...8 { tap(0.1); expect(chapter, page, "forward to \(page)") }
            for page in [7, 6, 5] { tap(0.9); expect(chapter, page, "back to \(page)") }
            app.swipeRight()
            expect(chapter, 6, "forward again")
            app.terminate()
        }
    }

    /// Right to left, the default: forward is the left edge.
    @MainActor func testTapsBackAndForth() {
        open(2)
        expect(2, 1, "open")
        for page in 2...5 { tap(0.1); expect(2, page, "forward to \(page)") }
        for page in [4, 3] { tap(0.9); expect(2, page, "back to \(page)") }
        for page in [4, 5] { tap(0.1); expect(2, page, "forward again to \(page)") }
        for _ in 0..<3 {
            tap(0.9); expect(2, 4, "zigzag back")
            tap(0.1); expect(2, 5, "zigzag forward")
        }
    }

    @MainActor func testSwipesBackAndForth() {
        open(3)
        for page in 2...5 { app.swipeRight(); expect(3, page, "swipe forward to \(page)") }
        for page in [4, 3] { app.swipeLeft(); expect(3, page, "swipe back to \(page)") }
        for page in 4...6 { app.swipeRight(); expect(3, page, "swipe forward again to \(page)") }
    }

    @MainActor func testQuickTaps() {
        open(4)
        for _ in 0..<4 { tap(0.1) }
        expect(4, 5, "four quick taps forward")
        for _ in 0..<3 { tap(0.9) }
        expect(4, 2, "three quick taps back")
        tap(0.1); tap(0.9); tap(0.1); tap(0.1)
        expect(4, 4, "quick back and forth")
    }

    @MainActor func testAcrossChapters() {
        open(5)
        for _ in 0..<7 { app.swipeRight() }
        expect(5, 8, "last page")
        app.swipeRight()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Chapter 06")).firstMatch.waitForExistence(timeout: 3))
        capture("Between two chapters")
        app.swipeRight()
        expect(6, 1, "into the next chapter")
        app.swipeRight()
        expect(6, 2, "on in the next chapter")
        for _ in 0..<3 { app.swipeLeft() }
        expect(5, 8, "back to the last page of the chapter before")
        app.swipeLeft()
        expect(5, 7, "further back")
    }

    /// Without the card, the next chapter's first page follows the last one.
    @MainActor func testAcrossChaptersWithoutCard() {
        open(7, ["reader.next": "YES"])
        for page in 2...8 { tap(0.1); expect(7, page, "forward to \(page)") }
        tap(0.1)
        expect(8, 1, "into the next chapter")
        tap(0.9)
        expect(7, 8, "back again")
    }

    @MainActor func testLeftToRight() {
        open(9, ["mode": "Left to right"])
        for page in 2...4 { tap(0.9); expect(9, page, "forward to \(page)") }
        tap(0.1); expect(9, 3, "back")
        app.swipeLeft(); expect(9, 4, "swipe forward")
        app.swipeRight(); expect(9, 3, "swipe back")
    }

    @MainActor func testVertical() {
        open(10, ["mode": "Vertical"])
        for page in 2...4 { app.swipeUp(); expect(10, page, "forward to \(page)") }
        app.swipeDown(); expect(10, 3, "back")
        tap(0.5, 0.9); expect(10, 4, "tap forward")
        tap(0.5, 0.1); expect(10, 3, "tap back")
    }

    /// The strip moves by what the finger moves, down and up again, through a chapter's end.
    @MainActor func testLongStrip() {
        open(11, ["mode": "Long strip", "reader.next": "YES"])
        func drag(_ from: CGFloat, _ to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        func order(_ place: [Int]) -> Int { place[0] * 8 + place[1] }
        /// The page at the middle, or next to it where the middle is on a page's label.
        func middle() -> Int? { (shown() ?? shown(at: 0.62)).map(order) }
        var last = middle() ?? 0
        XCTAssertEqual(last, order([11, 1]), "opens on the first page")
        for step in 0..<16 {
            drag(0.8, 0.3)
            let now = middle() ?? last
            if now < last || now > last + 1 { capture("Strip down \(step)") }
            XCTAssertTrue((last...last + 1).contains(now), "down \(step): from \(last) to \(now)")
            last = now
        }
        XCTAssertGreaterThan(last, order([11, 8]), "reached the next chapter")
        capture("Strip")
        for step in 0..<14 {
            drag(0.3, 0.8)
            let now = middle() ?? last
            if now > last || now < last - 1 { capture("Strip up \(step)") }
            XCTAssertTrue((last - 1...last).contains(now), "up \(step): from \(last) to \(now)")
            last = now
        }
        XCTAssertLessThan(last, order([11, 4]), "came back up")
    }

    @MainActor func testKeepsThePage() {
        open(13)
        for _ in 0..<4 { tap(0.1) }
        expect(13, 5, "before turning the screen")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 2))
        sleep(1)
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        expect(13, 5, "after turning it back")
        tap(0.5)
        let modes = app.buttons["Reading mode"].firstMatch
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
        capture("Controls")
        app.buttons["Close"].firstMatch.tap()
        app.buttons["reader.resume"].firstMatch.tap()
        waitForPage(of: 13)
        expect(13, 5, "opened again")
    }

    @MainActor func testTapInTheMiddleShowsAndHidesTheMenu() {
        open(1)
        let settings = app.buttons["Reader settings"]
        XCTAssertFalse(settings.exists, "opens without the menu")
        tap(0.5)
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        tap(0.5)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
    }

    @MainActor func testRightToLeftPutsTheNextChapterOnTheLeft() {
        open(14)
        tap(0.5)
        let next = app.buttons["Next chapter"], previous = app.buttons["Previous chapter"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertLessThan(next.frame.midX, previous.frame.midX)
        next.tap()
        expect(15, 1, "next chapter's button")
    }

    @MainActor func testNoteOnAHeldPage() {
        open(16, ["reader.longTap": "YES"])
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1)
        let note = app.buttons["Note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        for action in ["Set as cover", "Share", "Save"] {
            XCTAssertTrue(app.buttons[action].firstMatch.waitForExistence(timeout: 5), action)
        }
        capture("Page actions")
        note.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == %@", "Page note")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("A test note")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        tap(0.5)
        XCTAssertTrue(app.buttons["This page has a note"].waitForExistence(timeout: 5))
    }

    @MainActor func testArrowKeysTurnPages() {
        open(1)
        expect(1, 1, "open")
        app.typeKey(.leftArrow, modifierFlags: [])
        expect(1, 2, "left arrow")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect(1, 1, "right arrow")
    }
}
