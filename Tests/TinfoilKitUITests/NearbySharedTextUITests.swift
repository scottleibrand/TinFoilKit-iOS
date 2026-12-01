import Foundation
import XCTest

final class NearbySharedTextUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testNearbyTextComposerPreviewsOnlySelectedFields() throws {
        guard ProcessInfo.processInfo.environment["TFK_NEARBY_TEXT_UI_FIXTURE"] == "1" else {
            throw XCTSkip("Run the Nearby shared-text UI fixture on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        app.buttons["Ask options"].tap()
        app.buttons["Ask history"].tap()
        let thread = app.descendants(matching: .any)["ask-history-thread-FCE1DA3B-4C65-44EA-A970-63B0E805D100"].firstMatch
        for _ in 0..<5 where !thread.exists { app.swipeUp() }
        XCTAssertTrue(thread.waitForExistence(timeout: 5))
        thread.tap()
        let offer = app.descendants(matching: .any)["nearby-share-ask"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        offer.tap()
        let includeQuestion = app.switches["nearby-share-include-question"]
        let includeAnswer = app.switches["nearby-share-include-answer"]
        XCTAssertTrue(includeQuestion.waitForExistence(timeout: 5))
        XCTAssertEqual(includeQuestion.value as? String, "0")
        XCTAssertEqual(includeAnswer.value as? String, "0")
        includeAnswer.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let citation = app.switches["nearby-share-include-citation-2"]
        if !citation.isHittable { app.swipeUp() }
        citation.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        app.buttons["nearby-share-preview"].tap()
        XCTAssertTrue(app.navigationBars["Share preview"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Reviewed lighthouse answer [2]."].exists)
        XCTAssertTrue(app.staticTexts["[2] Lighthouse handbook"].exists)
        XCTAssertFalse(app.staticTexts["Unshared lighthouse question"].exists)
        XCTAssertFalse(app.staticTexts["[1] Unshared first citation"].exists)
        XCTAssertFalse(app.staticTexts["Unshared citation excerpt."].exists)
    }

    func testNearbyReceivedTextIsSearchableAndReopensSelectedCitation() throws {
        guard ProcessInfo.processInfo.environment["TFK_NEARBY_TEXT_UI_FIXTURE"] == "1" else {
            throw XCTSkip("Run the Nearby shared-text UI fixture on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        let question = app.textViews["ask-question"].exists ? app.textViews["ask-question"] : app.textFields["ask-question"]
        question.tap()
        question.typeText("bronzecistern")
        app.buttons["Search"].tap()
        let received = app.staticTexts["Shared cistern result"]
        XCTAssertTrue(received.waitForExistence(timeout: 20))
        received.tap()
        let citation = app.buttons["nearby-shared-citation-2"]
        if !citation.isHittable { app.swipeUp() }
        XCTAssertTrue(citation.waitForExistence(timeout: 5))
        citation.tap()
        XCTAssertTrue(app.navigationBars["Shared citation"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Offline cistern excerpt."].exists)
    }

    func testNearbyPublisherPreviewUsesReviewedPageTextAndCleanURL() throws {
        guard ProcessInfo.processInfo.environment["TFK_NEARBY_TEXT_UI_FIXTURE"] == "1" else {
            throw XCTSkip("Run the Nearby shared-text UI fixture on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        app.buttons["Ask options"].tap()
        app.buttons["Saved web sources"].tap()
        let source = app.staticTexts["Fixture publisher guidance"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        source.tap()
        let offer = app.descendants(matching: .any)["nearby-share-web"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        offer.tap()
        let url = app.textFields["nearby-share-web-url"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        XCTAssertEqual(url.value as? String, "https://www.epa.gov/water-fixture")
        app.buttons["nearby-share-preview"].tap()
        XCTAssertTrue(app.navigationBars["Share preview"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Independently captured fixture page."].exists)
        XCTAssertFalse(app.staticTexts["Provider-only citation text."].exists)
    }

    func testSavedOnlineAnswerPreviewRetainsOnlyOriginalCitations() throws {
        let app = try searchAskFixture("stagingpetrel")
        let saved = app.staticTexts["Stagingpetrel private question"]
        XCTAssertTrue(saved.waitForExistence(timeout: 20))
        saved.tap()
        let offer = app.descendants(matching: .any)["nearby-share-online-answer"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        offer.tap()
        let includeQuestion = app.switches["nearby-share-include-question"]
        XCTAssertTrue(includeQuestion.waitForExistence(timeout: 5))
        XCTAssertEqual(includeQuestion.value as? String, "0")
        let includeExcerpt = app.switches["nearby-share-include-publisher-text-1"]
        for _ in 0..<3 where !includeExcerpt.isHittable { app.swipeUp() }
        XCTAssertTrue(includeExcerpt.exists)
        XCTAssertEqual(includeExcerpt.value as? String, "0")
        app.buttons["nearby-share-preview"].tap()
        XCTAssertTrue(app.navigationBars["Share preview"].waitForExistence(timeout: 8))
        let original = app.descendants(matching: .any)["nearby-shared-original-1"].firstMatch
        for _ in 0..<3 where !original.exists { app.swipeUp() }
        XCTAssertTrue(original.exists)
        XCTAssertFalse(app.staticTexts["Stagingpetrel private question"].exists)
        XCTAssertFalse(app.staticTexts["Uncited search hit"].exists)
        XCTAssertFalse(app.staticTexts["Unshared provider response snippet."].exists)
        XCTAssertFalse(app.staticTexts["Independently captured provider page."].exists)
    }

    func testReceivedOnlineAnswerReopensSavedPublisherExcerpt() throws {
        let app = try searchAskFixture("bronzeternwater")
        let received = app.staticTexts["Shared bronze tern answer"]
        XCTAssertTrue(received.waitForExistence(timeout: 20))
        received.tap()
        XCTAssertTrue(app.navigationBars["Shared online answer"].waitForExistence(timeout: 5))
        let original = app.descendants(matching: .any)["nearby-shared-original-1"].firstMatch
        for _ in 0..<3 where !original.exists { app.swipeUp() }
        XCTAssertTrue(original.exists)
        let excerpt = app.buttons["nearby-shared-excerpt-1"]
        if !excerpt.isHittable { app.swipeUp() }
        XCTAssertTrue(excerpt.waitForExistence(timeout: 5))
        excerpt.tap()
        XCTAssertTrue(app.navigationBars["Shared citation"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Offline bronze tern publisher excerpt."].exists)
    }

    private func searchAskFixture(_ phrase: String) throws -> XCUIApplication {
        guard ProcessInfo.processInfo.environment["TFK_NEARBY_TEXT_UI_FIXTURE"] == "1" else {
            throw XCTSkip("Run the Nearby shared-text UI fixture on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        let question = app.textViews["ask-question"].exists ? app.textViews["ask-question"] : app.textFields["ask-question"]
        question.tap()
        question.typeText(phrase)
        app.buttons["Search"].tap()
        return app
    }
}
