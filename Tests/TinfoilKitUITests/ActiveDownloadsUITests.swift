import XCTest

final class ActiveDownloadsUITests: XCTestCase {
    func testLibraryDownloadCanBePausedFromAnotherTab() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TFK_TEST_LIVE_PACK_DOWNLOAD"] == "1",
                          "Use a dedicated simulator without Appropedia installed and a Wi-Fi connection.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.buttons["Content packs"].tap()

        let download = app.buttons["pack-download-appropedia-en-2026-02"]
        for _ in 0..<10 where !download.exists {
            app.swipeUp()
        }
        XCTAssertTrue(download.exists, app.debugDescription)
        download.tap()

        let banner = app.buttons["active-downloads-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        app.tabBars.buttons["Household"].tap()
        XCTAssertTrue(app.navigationBars["Household"].waitForExistence(timeout: 5))
        XCTAssertTrue(banner.exists)
        XCTAssertEqual(banner.label, "Appropedia")
        banner.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 5))
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["pack-download-appropedia-en-2026-02"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
    }
}
