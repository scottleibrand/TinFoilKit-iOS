import XCTest

final class MonitorUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testWashingtonUpdatesShowsTheRoadClosureOptIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-nwsAlertArea", "WA", "-wsdotClosureAdvisories", "NO"]
        app.launch()
        app.tabBars.buttons["Updates"].tap()
        XCTAssertTrue(app.navigationBars["Updates"].waitForExistence(timeout: 8))
        let settings = app.buttons["Road closure settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let roadStatus = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "WSDOT road closures", "Off")
        ).firstMatch
        XCTAssertTrue(roadStatus.exists)
        settings.tap()
        XCTAssertTrue(app.navigationBars["WSDOT road closures"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Show WSDOT road closures"].value as? String, "0")
    }

    func testOregonUpdatesShowsWeatherWithoutWashingtonRoadControls() {
        let app = XCUIApplication()
        app.launchArguments = ["-nwsAlertArea", "OR", "-wsdotClosureAdvisories", "NO"]
        app.launch()
        app.tabBars.buttons["Updates"].tap()
        XCTAssertTrue(app.navigationBars["Updates"].waitForExistence(timeout: 8))
        let weather = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "NWS weather alerts", "Oregon")
        ).firstMatch
        XCTAssertTrue(weather.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Road closure settings"].exists)
    }

    func testRiverGaugeSettingsOpenFromUpdates() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        openRiverGauge(in: app)
        let picker = app.staticTexts["Find a station"]
        for _ in 0..<4 where !picker.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(picker.exists)
    }

    func testReopensSavedRiverObservationAndForecastAfterRelaunch() throws {
        guard ProcessInfo.processInfo.environment["TFK_TEST_NWPS_RIVER_FIXTURE"] == "1" else {
            throw XCTSkip("Stage the synthetic river cache on a dedicated simulator first.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-nwsAlertArea", ""]
        app.launch()
        openRiverGauge(in: app)
        XCTAssertTrue(app.staticTexts["Synthetic River at Test Station"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        openRiverGauge(in: app)
        XCTAssertTrue(app.staticTexts["Synthetic River at Test Station"].waitForExistence(timeout: 5))
        let observation = app.staticTexts["Latest observation"]
        let forecast = app.staticTexts["Forecast"]
        for _ in 0..<4 where !observation.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(observation.exists)
        XCTAssertTrue(app.staticTexts["4.25 ft"].exists)
        for _ in 0..<4 where !forecast.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(forecast.exists)
        XCTAssertTrue(app.staticTexts["5.5 ft"].waitForExistence(timeout: 5))
    }

    private func openRiverGauge(in app: XCUIApplication) {
        app.tabBars.buttons["Updates"].tap()
        let gauge = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "River gauge")).firstMatch
        for _ in 0..<6 where !gauge.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(gauge.isHittable)
        gauge.tap()
        XCTAssertTrue(app.navigationBars["River gauge"].waitForExistence(timeout: 5))
    }
}
