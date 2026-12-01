import Foundation
import XCTest

final class SearchStorageUITests: XCTestCase {
    private let starterTitle = "Tinfoil Kit Offline Starter"
    private let starterEdition = "tinfoil-kit-offline-starter-2026-11"

    func testTitleSearchWorksAfterReclaimingTheArchiveIndex() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Use a dedicated simulator for search storage tests.")
        #else
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TFK_TEST_SEARCH_STORAGE"] == "1",
                          "Enable with TEST_RUNNER_TFK_TEST_SEARCH_STORAGE=1 on a dedicated simulator.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Library"].tap()
        try ensureBundledStarter(in: app)

        openSearchStorage(in: app)
        let titlesOnly = app.buttons["archive-search-titles-\(starterEdition)"]
        let buildFullText = app.buttons["archive-search-full-\(starterEdition)"]
        for _ in 0..<8 where !titlesOnly.isHittable && !buildFullText.isHittable {
            app.swipeUp(velocity: .slow)
        }
        if buildFullText.isHittable {
            buildFullText.tap()
        }
        XCTAssertTrue(titlesOnly.waitForExistence(timeout: 15), app.debugDescription)
        titlesOnly.tap()
        let confirm = app.buttons["Switch to titles only"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(buildFullText.waitForExistence(timeout: 10))
        XCTAssertEqual(buildFullText.label, "Build full-text index")
        XCTAssertTrue(app.staticTexts["Title search only"].firstMatch.exists)

        app.navigationBars["Library search storage"].buttons.firstMatch.tap()
        app.navigationBars["Offline readiness"].buttons.firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Earthquake safety")
        let result = app.staticTexts["Earthquake safety and local updates"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))

        // Return to the regular library root and check the persisted mode before enabling full text again.
        app.terminate()
        app.launch()
        app.tabBars.buttons["Library"].tap()
        openSearchStorage(in: app)
        for _ in 0..<8 where !buildFullText.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(buildFullText.isHittable, app.debugDescription)
        buildFullText.tap()
        XCTAssertTrue(titlesOnly.waitForExistence(timeout: 15))
        #endif
    }

    private func openSearchStorage(in app: XCUIApplication) {
        let readiness = app.buttons["Offline readiness"]
        XCTAssertTrue(readiness.waitForExistence(timeout: 10))
        readiness.tap()
        let storage = app.buttons["Library search storage"]
        XCTAssertTrue(storage.waitForExistence(timeout: 5))
        storage.tap()
        XCTAssertTrue(app.navigationBars["Library search storage"].waitForExistence(timeout: 5))
    }

    private func ensureBundledStarter(in app: XCUIApplication) throws {
        let starter = app.staticTexts[starterTitle]
        if starter.waitForExistence(timeout: 5) { return }
        let packs = app.buttons["Content packs"]
        XCTAssertTrue(packs.waitForExistence(timeout: 5))
        packs.tap()
        let install = app.buttons["Install bundled copy"]
        for _ in 0..<5 where !install.isHittable { app.swipeUp(velocity: .slow) }
        guard install.isHittable else { throw XCTSkip("Use the standard profile, which bundles Offline Starter.") }
        install.tap()
        XCTAssertTrue(app.staticTexts["Installed"].firstMatch.waitForExistence(timeout: 15))
        app.navigationBars["Content packs"].buttons.firstMatch.tap()
        XCTAssertTrue(starter.waitForExistence(timeout: 10))
    }
}
