import XCTest

final class ActiveDownloadsUITests: XCTestCase {
    func testLibraryDownloadCanBePausedFromAnotherTab() throws {
        guard let fixture = ProcessInfo.processInfo.environment["TFK_PACK_PROGRESS_FIXTURE_URL"],
              let port = URL(string: fixture)?.port else {
            throw XCTSkip("Start the slow HTTPS fixture on a dedicated simulator.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-packProgressFixtureURL", fixture]
        app.launch()
        app.buttons["Content packs"].tap()

        let download = app.buttons["pack-download-download-test-\(port)"]
        for _ in 0..<10 where !download.exists {
            app.swipeUp()
        }
        XCTAssertTrue(download.exists, app.debugDescription)
        download.tap()

        let banner = app.buttons["active-downloads-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        app.tabBars.buttons["Household"].tap()
        XCTAssertTrue(app.navigationBars["Household"].waitForExistence(timeout: 5))
        XCTAssertTrue(banner.exists)
        XCTAssertEqual(banner.label, "Download test archive")
        let progress = NSPredicate(format: "value CONTAINS %@", "%")
        expectation(for: progress, evaluatedWith: banner)
        waitForExpectations(timeout: 15)
        banner.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["download-byte-progress"].firstMatch.waitForExistence(timeout: 10))
        let estimate = app.staticTexts["download-time-estimate"].firstMatch
        XCTAssertTrue(estimate.waitForExistence(timeout: 15))
        XCTAssertTrue(estimate.label.contains("remaining"))
        app.buttons["Pause"].tap()
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        XCTAssertTrue(estimate.waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
    }
}
