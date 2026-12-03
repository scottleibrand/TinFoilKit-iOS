import XCTest

final class ActiveDownloadsUITests: XCTestCase {
    func testMapAreaDownloadCanBeManagedFromAnotherTabAndAfterRelaunch() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Run the map area download fixture on a dedicated simulator.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off",
                               "-lastOfflineMapPosition", "47.6062,-122.3321,14"]
        app.launchEnvironment["TFK_TEST_MAP_AREA_DOWNLOAD"] = "1"
        app.launch()

        let banner = app.buttons["active-downloads-banner"]
        let downloads = app.navigationBars["Downloads"]
        let pause = app.buttons["global-pause-map-area"]
        let resume = app.buttons["global-resume-map-area"]
        let discard = app.buttons["global-discard-map-area"]

        if banner.exists {
            banner.tap()
            XCTAssertTrue(downloads.waitForExistence(timeout: 8))
            if pause.exists {
                pause.tap()
                XCTAssertTrue(discard.waitForExistence(timeout: 8))
            }
            if discard.exists { discard.tap() }
            app.buttons["Done"].tap()
        }

        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let mapOptions = app.buttons["Import map data"]
        XCTAssertTrue(mapOptions.waitForExistence(timeout: 10))
        mapOptions.tap()
        app.buttons["Map downloads"].tap()
        XCTAssertTrue(app.navigationBars["Map downloads"].waitForExistence(timeout: 8))
        let save = app.buttons["Save visible area"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        app.buttons["Done"].tap()

        app.tabBars.buttons["Household"].tap()
        XCTAssertTrue(app.navigationBars["Household"].waitForExistence(timeout: 8))
        XCTAssertTrue(banner.waitForExistence(timeout: 8))
        banner.tap()
        XCTAssertTrue(downloads.waitForExistence(timeout: 8))
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()

        app.terminate()
        app.launch()
        XCTAssertTrue(banner.waitForExistence(timeout: 8))
        XCTAssertEqual(banner.value as? String, "Paused")
        banner.tap()
        XCTAssertTrue(downloads.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(discard.exists)
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 8))
        discard.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 8))
        #endif
    }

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
