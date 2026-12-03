import XCTest

final class OfflineSetupUITests: XCTestCase {
    private struct RegionFixture: Decodable {
        let url: String
        let sha256: String
        let downloadByteCount: Int64

        var arguments: [String] {
            [
                "-regionalCatalogFixtureURL", url,
                "-regionalCatalogFixtureSHA256", sha256,
                "-regionalCatalogFixtureBytes", String(downloadByteCount)
            ]
        }
    }

    override func setUp() {
        continueAfterFailure = false
    }

    func testWikipediaSetupSelectsDifferentEditionsInTwoLanguages() {
        let app = XCUIApplication()
        app.launchArguments = launchArguments
        app.launch()
        openSetup(in: app)
        let choices = app.buttons["setup-wikipedia"]
        XCTAssertTrue(choices.waitForExistence(timeout: 10))
        choices.tap()
        XCTAssertTrue(app.navigationBars["Wikipedia editions"].waitForExistence(timeout: 5))
        set(false, on: app.switches["setup-default-wikipedia"])

        let size = app.descendants(matching: .any)["setup-wikipedia-size"].firstMatch
        for _ in 0..<3 where !size.isHittable { app.swipeUp(velocity: .slow) }
        set(false, on: app.switches["setup-wikipedia-references"])
        let noSelection = description(of: size)

        func select(_ edition: String, language: String) {
            let picker = app.descendants(matching: .any)["setup-wikipedia-\(language)"].firstMatch
            for _ in 0..<3 where !picker.isHittable { app.swipeDown(velocity: .slow) }
            XCTAssertTrue(picker.isHittable)
            picker.tap()
            let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", edition)).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }

        select("Top articles, text only", language: "es")
        for _ in 0..<3 where !size.isHittable { app.swipeUp(velocity: .slow) }
        let oneLanguage = description(of: size)
        XCTAssertNotEqual(oneLanguage, noSelection)
        select("Top articles, introductions", language: "ja")
        for _ in 0..<3 where !size.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertNotEqual(description(of: size), oneLanguage)
        app.navigationBars["Wikipedia editions"].buttons["Offline setup"].tap()
        XCTAssertTrue(app.buttons["setup-start"].isEnabled)
        XCTAssertFalse(app.buttons["active-downloads-banner"].exists)
    }

    func testBooksAndRegionCanBeReviewedIndependentlyBeforeStartingDownloads() throws {
        #if !DEBUG || !targetEnvironment(simulator)
        throw XCTSkip("Run the guided selection test on a dedicated Debug simulator.")
        #else
        let fixture = RegionFixture(
            url: "https://127.0.0.1:9/bundle/manifest.json",
            sha256: String(repeating: "0", count: 64),
            downloadByteCount: 4_000_000
        )
        let app = XCUIApplication()
        app.launchArguments = launchArguments + fixture.arguments + [
            "-packProgressFixtureURL", "https://127.0.0.1:9/sample.zim"
        ]
        app.launch()
        openSetup(in: app)

        let start = app.buttons["setup-start"]
        let books = app.switches["setup-books"]
        let size = app.descendants(matching: .any)["setup-download-size"].firstMatch
        setOptionalModel(false, in: app)
        set(false, on: books)
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(size.exists)
        XCTAssertFalse(start.isEnabled)
        let emptyEstimate = description(of: size)

        set(true, on: books)
        XCTAssertTrue(start.isEnabled)
        XCTAssertNotEqual(description(of: size), emptyEstimate)
        XCTAssertFalse(app.buttons["active-downloads-banner"].exists)

        set(false, on: books)
        XCTAssertFalse(start.isEnabled)
        XCTAssertEqual(description(of: size), emptyEstimate)
        selectRegion("Synthetic region", in: app)
        XCTAssertTrue(start.isEnabled)
        XCTAssertEqual(books.value as? String, "0")
        XCTAssertTrue(description(of: size).contains(fixture.downloadByteCount.formatted(.byteCount(style: .file))))
        XCTAssertFalse(app.buttons["setup-resume-region"].exists)
        XCTAssertFalse(app.buttons["active-downloads-banner"].exists)

        selectRegion("No region", in: app)
        XCTAssertFalse(start.isEnabled)
        XCTAssertEqual(description(of: size), emptyEstimate)

        let model = app.switches["setup-model"]
        if model.exists, model.isEnabled {
            set(true, on: model)
            XCTAssertTrue(start.isEnabled)
            XCTAssertEqual(books.value as? String, "0")
            XCTAssertNotEqual(description(of: size), emptyEstimate)
            XCTAssertFalse(app.buttons["active-downloads-banner"].exists)
            set(false, on: model)
            XCTAssertFalse(start.isEnabled)
        }
        #endif
    }

    func testSetupChecksInstallStorageBeforeStartingDownloads() throws {
        #if DEBUG && targetEnvironment(simulator)
        let fixture = RegionFixture(url: "https://127.0.0.1:9/bundle/manifest.json",
                                    sha256: String(repeating: "0", count: 64), downloadByteCount: 4_000_000)
        let app = XCUIApplication()
        app.launchArguments = launchArguments + fixture.arguments + ["-offlineSetupFixtureAvailableBytes", "8000000"]
        app.launch()
        openSetup(in: app)
        set(false, on: app.switches["setup-books"])
        setOptionalModel(false, in: app)
        selectRegion("Synthetic region", in: app)

        let download = app.descendants(matching: .any)["setup-download-size"].firstMatch
        let needed = app.descendants(matching: .any)["setup-storage-needed"].firstMatch
        let available = app.descendants(matching: .any)["setup-storage-available"].firstMatch
        let shortfall = app.staticTexts["setup-storage-shortfall"]
        XCTAssertTrue(description(of: download).contains(fixture.downloadByteCount.formatted(.byteCount(style: .file))))
        XCTAssertTrue(description(of: needed).contains(Int64(12_000_000).formatted(.byteCount(style: .file))))
        XCTAssertTrue(description(of: available).contains(Int64(8_000_000).formatted(.byteCount(style: .file))))
        XCTAssertTrue(shortfall.label.contains(Int64(4_000_000).formatted(.byteCount(style: .file))))
        XCTAssertFalse(app.buttons["setup-start"].isEnabled)
        XCTAssertFalse(app.buttons["active-downloads-banner"].exists)
        selectRegion("No region", in: app)
        XCTAssertTrue(shortfall.waitForNonExistence(timeout: 5))
        #else
        throw XCTSkip("Run the capacity fixture on a Debug simulator.")
        #endif
    }

    func testGuidedRegionalDownloadResumesAfterRelaunchAndOpensInMap() throws {
        guard let configuration = ProcessInfo.processInfo.environment["TINFOILKIT_REGIONAL_CATALOG_FIXTURE"] else {
            throw XCTSkip("Pass the local HTTPS configuration in TEST_RUNNER_TINFOILKIT_REGIONAL_CATALOG_FIXTURE.")
        }
        let fixture = try JSONDecoder().decode(RegionFixture.self, from: Data(configuration.utf8))
        let app = XCUIApplication()
        app.launchArguments = launchArguments + fixture.arguments
        app.launch()
        openSetup(in: app)
        if app.switches["setup-books"].exists, app.switches["setup-books"].isEnabled {
            set(false, on: app.switches["setup-books"])
        }
        setOptionalModel(false, in: app)
        selectRegion("Synthetic region", in: app)

        let start = app.buttons["setup-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let resume = app.buttons["setup-resume-region"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30), "The fixture interrupts the first place-data transfer.")

        app.terminate()
        app.launch()
        openSetup(in: app)
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        resume.tap()

        let status = app.descendants(matching: .any)["setup-region-status"].firstMatch
        let installed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND (label CONTAINS[c] %@ OR value CONTAINS[c] %@)",
                                   "Installed", "Installed"), object: status
        )
        wait(for: [installed], timeout: 25)
        app.navigationBars["Offline setup"].buttons["Done"].tap()
        verifySyntheticRegionInMap(in: app)
    }

    func testRegionalDownloadContinuesAcrossTabsAndResumesFromDownloads() throws {
        guard let configuration = ProcessInfo.processInfo.environment["TFK_REGIONAL_GLOBAL_FIXTURE"] else {
            throw XCTSkip("Pass the --hold-first-transfer HTTPS fixture configuration in TEST_RUNNER_TFK_REGIONAL_GLOBAL_FIXTURE.")
        }
        let fixture = try JSONDecoder().decode(RegionFixture.self, from: Data(configuration.utf8))
        let app = XCUIApplication()
        app.launchArguments = launchArguments + fixture.arguments + ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        openSetup(in: app)
        set(false, on: app.switches["setup-books"])
        setOptionalModel(false, in: app)
        selectRegion("Synthetic region", in: app)

        let start = app.buttons["setup-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let setupDone = app.navigationBars["Offline setup"].buttons["Done"]
        XCTAssertTrue(setupDone.isEnabled, "The regional download must be able to continue after leaving setup.")
        setupDone.tap()

        app.tabBars.buttons["Ask"].tap()
        let banner = app.buttons["active-downloads-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertEqual(banner.label, "Synthetic region")
        let receiving = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value ENDSWITH %@", "%"), object: banner
        )
        wait(for: [receiving], timeout: 12)

        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.tap()
        question.typeText("rolling boil")
        let passage = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "How to Make Water Safe in an Emergency")
        ).firstMatch
        let search = app.buttons["Search"]
        XCTAssertTrue(search.isEnabled)
        search.tap()
        XCTAssertTrue(passage.waitForExistence(timeout: 12))
        let ask = app.buttons["ask-submit"]
        XCTAssertTrue(ask.isEnabled)
        ask.tap()
        XCTAssertTrue(ask.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        XCTAssertTrue(passage.exists)
        XCTAssertTrue((banner.value as? String)?.hasSuffix("%") == true,
                      "Ask must work while the region is still downloading.")
        banner.tap()

        let pause = app.buttons["global-pause-region"]
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        XCTAssertTrue(pause.isEnabled)
        pause.tap()
        let resume = app.buttons["global-resume-region"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars["Downloads"].buttons["Done"].tap()

        app.tabBars.buttons["Household"].tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "The paused regional download should still be reachable.")
        XCTAssertEqual(banner.label, "Synthetic region")
        banner.tap()
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        resume.tap()
        app.navigationBars["Downloads"].buttons["Done"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 25), "The fixture requires a valid range request to finish.")
        verifySyntheticRegionInMap(in: app)
    }

    private func verifySyntheticRegionInMap(in app: XCUIApplication) {
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let credit = app.descendants(matching: .any)["Tinfoil Kit synthetic basemap fixture"].firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 15), "Map should show the downloaded bundle.")

        app.buttons["Import map data"].tap()
        app.buttons["Installed regional bundles"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic region"].firstMatch.waitForExistence(timeout: 5))
        let remove = app.buttons["remove-regional-bundle-Synthetic region"]
        for _ in 0..<4 where !remove.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(remove.isHittable)
        remove.tap()
        app.buttons["Remove Synthetic region"].tap()
        XCTAssertTrue(app.staticTexts["Synthetic region"].firstMatch.waitForNonExistence(timeout: 5))
    }

    func testEssentialsStartFromSetupAndCanBePausedAfterDismissal() throws {
        guard let fixture = ProcessInfo.processInfo.environment["TFK_PACK_PROGRESS_FIXTURE_URL"],
              let port = URL(string: fixture)?.port else {
            throw XCTSkip("Start the slow HTTPS pack fixture on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = launchArguments + ["-packProgressFixtureURL", fixture]
        app.launch()
        openSetup(in: app)
        set(true, on: app.switches["setup-books"])
        setOptionalModel(false, in: app)

        let start = app.buttons["setup-start"]
        XCTAssertTrue(start.isEnabled)
        start.tap()
        app.navigationBars["Offline setup"].buttons["Done"].tap()
        let banner = app.buttons["active-downloads-banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertEqual(banner.label, "Download test archive")
        let receiving = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value ENDSWITH %@", "%"), object: banner
        )
        wait(for: [receiving], timeout: 12)
        banner.tap()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["pack-download-download-test-\(port)"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
    }

    private var launchArguments: [String] {
        ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off"]
    }

    private func openSetup(in app: XCUIApplication) {
        let readiness = app.buttons["Offline readiness"]
        XCTAssertTrue(readiness.waitForExistence(timeout: 10))
        readiness.tap()
        let setup = app.buttons["Set up offline"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        setup.tap()
        XCTAssertTrue(app.navigationBars["Offline setup"].waitForExistence(timeout: 8))
    }

    private func setOptionalModel(_ enabled: Bool, in app: XCUIApplication) {
        let model = app.switches["setup-model"]
        if model.exists, model.isEnabled { set(enabled, on: model) }
    }

    private func set(_ enabled: Bool, on control: XCUIElement) {
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        let value = enabled ? "1" : "0"
        if control.value as? String != value {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(control.value as? String, value)
    }

    private func selectRegion(_ title: String, in app: XCUIApplication) {
        let region = app.descendants(matching: .any)["setup-region"].firstMatch
        XCTAssertTrue(region.waitForExistence(timeout: 8))
        region.tap()
        let option = app.buttons[title].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        option.tap()
    }

    private func description(of element: XCUIElement) -> String {
        ([element.label, element.value as? String].compactMap { $0 } + element.staticTexts.allElementsBoundByIndex.map(\.label))
            .joined(separator: " ")
    }
}
