import XCTest

final class NearbyPublicWebUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testVerifiedWaterReferenceOpensFromOfflineAskSearch() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        let question = app.textViews["ask-question"].exists ? app.textViews["ask-question"] : app.textFields["ask-question"]
        question.tap()
        question.typeText("rolling boil")
        app.buttons["Search"].tap()

        let match = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "How to Make Water Safe in an Emergency"
        )).firstMatch
        XCTAssertTrue(app.staticTexts["Matching passages"].waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<8 where !match.isHittable {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(match.isHittable, app.debugDescription)
        match.tap()
        XCTAssertTrue(app.staticTexts["Verified publisher edition"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Centers for Disease Control and Prevention"].exists)
        XCTAssertTrue(app.staticTexts["Bundled with Tinfoil Kit"].exists)
        XCTAssertTrue(app.staticTexts["U.S. public-domain excerpt · MIT-licensed Tinfoil Kit notes"].exists)
    }

    func testVerifiedFoodReferenceAvailableInSavedWebSources() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        app.buttons["Ask options"].tap()
        app.buttons["Saved web sources"].tap()
        let title = app.staticTexts["Food Safety During Power Outages"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap()
        XCTAssertTrue(app.staticTexts["Verified publisher edition"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["U.S. Food and Drug Administration"].exists)
        XCTAssertTrue(app.staticTexts["Edition Source reviewed December 1, 2026"].exists)
        XCTAssertFalse(app.buttons["nearby-share-web"].exists)
    }
}
