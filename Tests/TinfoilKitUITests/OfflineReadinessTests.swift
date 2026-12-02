import XCTest

final class OfflineReadinessTests: XCTestCase {
    func testDownloadedModelCitesTheSampleReferenceAndRemembersChatContext() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DOWNLOADED_MODEL"] == "1",
                          "Requires a complete Gemma download staged on a dedicated simulator.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "YES", "-preferDownloadedOfflineModel", "YES"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        app.buttons["Ask options"].tap()
        app.buttons["Offline model"].tap()
        let resume = app.buttons["Resume download"]
        if resume.exists { resume.tap() }
        XCTAssertTrue(app.staticTexts["Available offline"].waitForExistence(timeout: 60))
        app.buttons["Done"].tap()
        app.tabBars.buttons["Library"].tap()
        app.buttons["Offline readiness"].tap()
        app.buttons["Run offline checks"].tap()
        app.buttons["Try an on-device answer"].tap()
        let result = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "On-device answer passed")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 180))

        app.tabBars.buttons["Ask"].tap()
        app.buttons["Ask options"].tap()
        app.buttons["Offline Chat"].tap()
        let message = app.descendants(matching: .any)["Message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.tap()
        message.typeText("My code word is Juniper. Reply with only OK.")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 180))
        message.tap()
        message.typeText("What is my code word? Reply with just the word.")
        app.buttons["Send"].tap()
        let reply = app.staticTexts.matching(NSPredicate(format: "label MATCHES[c] %@", "Juniper[.!]?")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 180))
    }

    func testHomeCoverageFindsInstalledRegionalPlaceAndRouteData() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TINFOILKIT_HOME_READINESS_FIXTURE"] == "1",
                          "Requires a synthetic regional bundle and saved Home on the dedicated simulator.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let readiness = app.buttons["Offline readiness"]
        XCTAssertTrue(readiness.waitForExistence(timeout: 10))
        readiness.tap()
        XCTAssertTrue(app.staticTexts["Coverage at Home"].waitForExistence(timeout: 5))
        for label in ["Regional places", "Offline routing"] {
            let covered = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ AND (label CONTAINS %@ OR value == %@)",
                            label, "Inside coverage", "Inside coverage")
            ).firstMatch
            XCTAssertTrue(covered.waitForExistence(timeout: 10), label)
        }
        let regionalBundle = app.staticTexts["Basemap, places and routing files present"]
        for _ in 0..<8 where !regionalBundle.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(regionalBundle.waitForExistence(timeout: 5))
    }

    func testOfflineReadinessOpensInstalledPDFAndItsIndexedPassage() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        guard app.staticTexts["Offline Ask PDF Fixture"].waitForExistence(timeout: 8) else {
            throw XCTSkip("Stage the synthetic PDF fixture as an installed Library archive.")
        }
        app.buttons["Offline readiness"].tap()
        app.buttons["Run offline checks"].tap()
        XCTAssertTrue(app.navigationBars["Run offline checks"].waitForExistence(timeout: 5))
        app.buttons["Open a sample PDF"].tap()
        let pdf = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "PDF passed")).firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 10))

        let topic = app.textFields["Topic in your library"]
        XCTAssertTrue(topic.waitForExistence(timeout: 5))
        topic.tap()
        topic.typeText("ceramic filtration protozoa")
        app.buttons["Find citable passages"].tap()
        let passage = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Passage search passed")).firstMatch
        XCTAssertTrue(passage.waitForExistence(timeout: 10))
    }

    func testInstalledVerificationFindsSameSizeArchiveDamage() throws {
        guard ProcessInfo.processInfo.environment["TFK_TEST_INSTALLED_INTEGRITY_FIXTURE"] == "1" else {
            throw XCTSkip("Stage a same-size damaged ZIM in the dedicated simulator Library.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off"]
        app.launch()
        let readiness = app.buttons["Offline readiness"]
        XCTAssertTrue(readiness.waitForExistence(timeout: 10))
        readiness.tap()
        app.buttons["Verify installed content"].tap()
        XCTAssertTrue(app.navigationBars["Verify installed content"].waitForExistence(timeout: 5))
        app.buttons["Check file sizes"].tap()
        XCTAssertTrue(app.staticTexts["File sizes checked"].firstMatch.waitForExistence(timeout: 20))
        let verify = app.buttons["Verify checksums"]
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: verify)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 20), .completed)
        verify.tap()
        let issue = app.staticTexts["The ZIM archive does not match its embedded checksum."]
        XCTAssertTrue(issue.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Integrity archive fixture"].exists)
    }

    func testOfflineReadinessAnswerCheckRespectsAskSetting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        let readiness = app.buttons["Offline readiness"]
        XCTAssertTrue(readiness.waitForExistence(timeout: 10))
        readiness.tap()
        app.buttons["Run offline checks"].tap()
        XCTAssertTrue(app.navigationBars["Run offline checks"].waitForExistence(timeout: 5))
        app.buttons["Try an on-device answer"].tap()
        let result = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "On-device answer unavailable")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
    }
}
