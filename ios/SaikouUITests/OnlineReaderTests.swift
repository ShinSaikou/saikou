import XCTest

/// Reads a chapter from an installed source, forward and back again, and checks that each page is the
/// one seen on the way there. The source and the title come from the environment, so that the
/// repository names neither: SAIKOU_UI_SOURCE and SAIKOU_UI_TITLE_ONLINE, a title on the source's first
/// page. `NetworkTests` leaves the source it installed behind and prints the title it read.
final class OnlineReaderTests: XCTestCase {
    private let pages = 6

    @MainActor func testPagesComeBackTheSame() throws {
        guard let source = ProcessInfo.processInfo.environment["SAIKOU_UI_SOURCE"],
              let title = ProcessInfo.processInfo.environment["SAIKOU_UI_TITLE_ONLINE"] else {
            throw XCTSkip("Set an installed source and one of its popular titles.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        // Settings that may have been left on by hand would change what the pages look like.
        app.launchArguments = ["-mode", "Right to left", "-reader.sawZones", "YES", "-reader.showZones", "NO",
                               "-reader.background", "1", "-reader.dims", "NO", "-reader.filters", "NO",
                               "-reader.gray", "NO", "-reader.inverted", "NO"]
        app.launch()
        app.buttons["tab.Browse"].firstMatch.tap()
        let search = app.textFields["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(source)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", source)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the source is installed")
        row.tap()
        let entry = app.buttons[title].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "the title is in the listing")
        entry.tap()
        let start = app.buttons["reader.resume"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 30), "the title has chapters")
        start.tap()
        // The reader opens with its menu hidden, so wait for the page.
        let opened = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Page ")).firstMatch
        XCTAssertTrue(opened.waitForExistence(timeout: 30), "the reader shows a page")
        func tap(_ x: CGFloat) { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap() }

        // Right to left, the default: forward is the left edge.
        var seen: [[Int]] = []
        for page in 1...pages {
            if page > 1 { tap(0.1) }
            seen.append(try settled(app, besides: seen.last))
            keep(app, "Page \(page)")
        }
        for page in stride(from: pages - 1, through: 1, by: -1) {
            tap(0.9)
            let back = try settled(app, besides: seen[page])
            XCTAssertLessThan(distance(back, seen[page - 1]), 3, "back on page \(page)")
        }
        for page in 2...pages {
            tap(0.1)
            let again = try settled(app, besides: seen[page - 2])
            XCTAssertLessThan(distance(again, seen[page - 1]), 3, "forward again to page \(page)")
        }
    }

    /// The screen once the page is there, nothing moves and it shows something else than `before`.
    @MainActor private func settled(_ app: XCUIApplication, besides before: [Int]?) throws -> [Int] {
        var last: [Int]?
        for _ in 0..<80 {
            let now = try look()
            if let last, !app.activityIndicators.firstMatch.exists, distance(now, last) < 1, before.map({ distance(now, $0) > 3 }) ?? true { return now }
            last = now
            usleep(250_000)
        }
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.lifetime = .keepAlways
        add(picture)
        throw NSError(domain: "OnlineReaderTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "No new page within 20 s"])
    }

    /// The middle of the screen in gray, 24 by 24.
    @MainActor private func look() throws -> [Int] {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let (w, h) = (CGFloat(image.width), CGFloat(image.height))
        let middle = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: h * 0.1, width: w, height: h * 0.8)))
        let context = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 24,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.interpolationQuality = .high
        context.draw(middle, in: CGRect(x: 0, y: 0, width: 24, height: 24))
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<576).map { Int(pixels[$0]) }
    }

    private func distance(_ a: [Int], _ b: [Int]) -> Double {
        Double(zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) }) / Double(a.count)
    }

    @MainActor private func keep(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
