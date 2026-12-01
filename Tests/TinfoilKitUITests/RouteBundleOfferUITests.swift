import XCTest

final class RouteBundleOfferUITests: XCTestCase {
    func testDirectionsOffersCoveringRegionAndKeepsTripAfterResumingDownload() throws {
        struct Fixture: Decodable {
            let url: String
            let sha256: String
            let downloadByteCount: Int64
        }

        guard let configuration = ProcessInfo.processInfo.environment["TINFOILKIT_REGIONAL_CATALOG_FIXTURE"] else {
            throw XCTSkip("Pass a fresh loopback HTTPS fixture in TEST_RUNNER_TINFOILKIT_REGIONAL_CATALOG_FIXTURE.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(configuration.utf8))
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off",
            "-regionalCatalogFixtureURL", fixture.url,
            "-regionalCatalogFixtureSHA256", fixture.sha256,
            "-regionalCatalogFixtureBytes", String(fixture.downloadByteCount),
            "-regionalCatalogFixtureBounds", "-122.005,47.496,-121.999,47.504"
        ]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }

        let directions = app.buttons["Directions"]
        XCTAssertTrue(directions.waitForExistence(timeout: 10))
        directions.tap()
        let driving = app.segmentedControls.buttons["Driving"]
        XCTAssertTrue(driving.waitForExistence(timeout: 5))
        driving.tap()
        let origin = app.buttons["route-endpoint-origin"]
        let destination = app.buttons["route-endpoint-destination"]
        let find = app.buttons["Find offline route"]
        let offer = app.buttons["route-bundle-synthetic-regional-fixture"]
        choose("47.503, -122.004", for: origin, in: app)
        XCTAssertFalse(offer.exists)
        choose("47.500, -122.002", for: destination, in: app)
        let originBefore = origin.label
        let destinationBefore = destination.label
        XCTAssertTrue(find.exists)
        XCTAssertFalse(find.isEnabled)
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        XCTAssertTrue(offer.label.contains("Synthetic region"))
        offer.tap()

        let review = app.buttons["Review download"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertTrue(review.isEnabled, "The recommended region should already be selected.")
        review.tap()
        let start = app.buttons["Download and install"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let resume = app.buttons["Resume download"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30), "The first place-data response is interrupted.")
        resume.tap()

        XCTAssertTrue(find.waitForExistence(timeout: 25), "Installation should return to the Directions form.")
        XCTAssertTrue(find.isEnabled)
        XCTAssertFalse(offer.exists)
        XCTAssertEqual(origin.label, originBefore)
        XCTAssertEqual(destination.label, destinationBefore)
        XCTAssertTrue(driving.isSelected)
        find.tap()

        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Driving · ")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15), "The installed graph should calculate the same trip.")
        let steps = app.buttons["Route steps"]
        XCTAssertTrue(steps.waitForExistence(timeout: 5))
        steps.tap()
        XCTAssertTrue(app.navigationBars["Route steps"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells.firstMatch.exists)
        app.buttons["Done"].tap()

        app.buttons["Import map data"].tap()
        app.buttons["Installed regional bundles"].tap()
        let installed = app.staticTexts["Synthetic region"].firstMatch
        XCTAssertTrue(installed.waitForExistence(timeout: 5))
        app.buttons["Remove regional bundle"].tap()
        app.buttons["Remove Synthetic region"].tap()
        XCTAssertTrue(installed.waitForNonExistence(timeout: 5))
    }

    private func choose(_ coordinates: String, for endpoint: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5))
        endpoint.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(coordinates)
        let result = app.staticTexts["Coordinates"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        result.tap()
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5))
    }
}
