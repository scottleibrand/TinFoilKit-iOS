import Foundation
import XCTest

final class LibraryAndMapsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testPrivateArchiveReceiverShowsPairingCodeAndCancels() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.tabBars.buttons["Library"].tap()
        app.buttons["Find nearby"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let localNetwork = springboard.alerts.containing(NSPredicate(
            format: "label CONTAINS[c] %@", "local network"
        )).firstMatch
        if localNetwork.waitForExistence(timeout: 3) {
            let allow = localNetwork.buttons["Allow"]
            if allow.exists { allow.tap() }
        }
        let receive = app.buttons["Receive a private archive"]
        if !receive.isHittable { app.swipeUp() }
        XCTAssertTrue(receive.waitForExistence(timeout: 5))
        receive.tap()
        app.buttons["Start receiving"].tap()
        let code = app.images["Receiver pairing QR code"]
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Accept archive"].exists)
        app.buttons["Cancel receiving"].tap()
        XCTAssertTrue(app.buttons["Start receiving"].waitForExistence(timeout: 5))
        XCTAssertFalse(code.exists)
    }

    func testHouseholdHostCanTurnFamilyEditingOffDuringAShare() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Run the loopback host fixture on a dedicated simulator.")
        #else
        let app = XCUIApplication()
        app.launchEnvironment["TFK_TEST_HOUSEHOLD_LOOPBACK"] = "1"
        app.launch()
        app.tabBars.buttons["Household"].tap()
        let sharing = app.buttons["Share on local network"]
        for _ in 0..<4 where !sharing.isHittable { app.swipeUp() }
        sharing.tap()
        let notes = app.switches["Notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        notes.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(notes.value as? String, "1")
        let editing = app.switches["Let family edit shared notes and pins"]
        for _ in 0..<4 where !editing.isHittable { app.swipeUp() }
        XCTAssertEqual(editing.value as? String, "0")
        editing.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(editing.value as? String, "1")
        let start = app.buttons["Start sharing"]
        for _ in 0..<3 where !start.isHittable { app.swipeUp() }
        start.tap()
        XCTAssertTrue(app.buttons["Stop sharing"].waitForExistence(timeout: 12))
        for _ in 0..<4 where !editing.isHittable { app.swipeDown() }
        XCTAssertEqual(editing.value as? String, "1")
        editing.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(editing.value as? String, "0")
        XCTAssertTrue(app.buttons["Stop sharing"].exists)
        #endif
    }

    func testHouseholdHostCanCancelOneInvitation() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Run the loopback host fixture on a dedicated simulator.")
        #else
        let app = XCUIApplication()
        app.launchEnvironment["TFK_TEST_HOUSEHOLD_LOOPBACK"] = "1"
        app.launch()
        app.tabBars.buttons["Household"].tap()
        let sharing = app.buttons["Share on local network"]
        for _ in 0..<4 where !sharing.isHittable { app.swipeUp() }
        sharing.tap()
        let reference = app.switches["Household check-in worksheet"]
        XCTAssertTrue(reference.waitForExistence(timeout: 10))
        if reference.value as? String != "1" {
            reference.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        }
        XCTAssertEqual(reference.value as? String, "1")
        let start = app.buttons["Start sharing"]
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let name = app.textFields["household-guest-name"]
        for _ in 0..<4 where !name.isHittable { app.swipeUp() }
        XCTAssertTrue(name.waitForExistence(timeout: 15), app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        for guest in ["Alice phone", "Bob tablet"] {
            for _ in 0..<4 where !name.isHittable { app.swipeDown() }
            name.tap()
            name.typeText(guest + "\n")
            let invitation = app.buttons["Cancel invitation for \(guest)"]
            for _ in 0..<4 where !invitation.isHittable { app.swipeUp() }
            XCTAssertTrue(invitation.waitForExistence(timeout: 8), app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        }
        let alice = app.buttons["Cancel invitation for Alice phone"]
        for _ in 0..<3 where !alice.isHittable { app.swipeDown() }
        alice.tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: alice)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["Cancel invitation for Bob tablet"].exists)
        #endif
    }

    func testHouseholdHostCanShareOneVerifiedPublisherReference() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Run the loopback host fixture on a dedicated simulator.")
        #else
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launchEnvironment["TFK_TEST_HOUSEHOLD_LOOPBACK"] = "1"
        app.launch()
        app.tabBars.buttons["Household"].tap()
        let sharing = app.buttons["Share on local network"]
        for _ in 0..<4 where !sharing.isHittable { app.swipeUp() }
        sharing.tap()
        let water = app.switches["How to Make Water Safe in an Emergency"]
        let food = app.switches["Food Safety During Power Outages"]
        for _ in 0..<4 where !food.isHittable { app.swipeUp() }
        XCTAssertTrue(water.waitForExistence(timeout: 5))
        XCTAssertEqual(water.value as? String, "0")
        XCTAssertEqual(food.value as? String, "0")
        water.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(water.value as? String, "1")
        XCTAssertEqual(food.value as? String, "0")
        let start = app.buttons["Start sharing"]
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let stop = app.buttons["Stop sharing"]
        XCTAssertTrue(stop.waitForExistence(timeout: 12))
        stop.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        #endif
    }

    func testHouseholdHostCanShareOneWeatherGuide() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Run the loopback host fixture on a dedicated simulator.")
        #else
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launchEnvironment["TFK_TEST_HOUSEHOLD_LOOPBACK"] = "1"
        app.launch()
        guard app.staticTexts["Weather Safety and Radio Directory"].waitForExistence(timeout: 8) else {
            throw XCTSkip("Install the published Weather Safety book in the dedicated simulator.")
        }
        app.tabBars.buttons["Household"].tap()
        let sharing = app.buttons["Share on local network"]
        for _ in 0..<4 where !sharing.isHittable { app.swipeUp() }
        sharing.tap()
        let tsunami = app.switches["Tsunami evacuation and return"]
        for _ in 0..<4 where !tsunami.isHittable { app.swipeUp() }
        XCTAssertTrue(tsunami.waitForExistence(timeout: 8))
        XCTAssertEqual(tsunami.value as? String, "0")
        tsunami.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(tsunami.value as? String, "1")
        let start = app.buttons["Start sharing"]
        for _ in 0..<6 where !start.isHittable { app.swipeUp() }
        start.tap()
        let stop = app.buttons["Stop sharing"]
        XCTAssertTrue(stop.waitForExistence(timeout: 12))
        stop.tap()
        #endif
    }

    func testHouseholdHostCanShareTheWeatherDirectoryWithoutSelectingChapters() throws {
        try verifyHouseholdHostCanShareCompleteBook("Weather Safety and Radio Directory", requiresInstalledBook: true)
    }

    func testHouseholdHostCanShareOfflineStarterWithoutSelectingChapters() throws {
        try verifyHouseholdHostCanShareCompleteBook("Tinfoil Kit Offline Starter", requiresInstalledBook: false)
    }

    private func verifyHouseholdHostCanShareCompleteBook(_ title: String, requiresInstalledBook: Bool) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Run the loopback host fixture on a dedicated simulator.")
        #else
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launchEnvironment["TFK_TEST_HOUSEHOLD_LOOPBACK"] = "1"
        app.launch()
        if requiresInstalledBook, !app.staticTexts[title].waitForExistence(timeout: 8) {
            throw XCTSkip("Install the published book in the dedicated simulator.")
        }
        app.tabBars.buttons["Household"].tap()
        let sharing = app.buttons["Share on local network"]
        for _ in 0..<4 where !sharing.isHittable { app.swipeUp() }
        sharing.tap()
        let directory = app.switches[title]
        for _ in 0..<6 where !directory.isHittable { app.swipeUp() }
        XCTAssertTrue(directory.waitForExistence(timeout: 8))
        XCTAssertEqual(directory.value as? String, "0")
        directory.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(directory.value as? String, "1")
        let start = app.buttons["Start sharing"]
        for _ in 0..<6 where !start.isHittable { app.swipeUp() }
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let stop = app.buttons["Stop sharing"]
        XCTAssertTrue(stop.waitForExistence(timeout: 22))
        stop.tap()
        #endif
    }

    func testDeferredQuestionSurvivesRelaunchWithoutAProviderKey() {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        func openProviders() {
            let options = app.buttons["Ask options"]
            XCTAssertTrue(options.waitForExistence(timeout: 10))
            options.tap()
            app.buttons["Online providers"].tap()
        }
        openProviders()
        let gptKey = app.buttons["Add GPT key"]
        XCTAssertTrue(gptKey.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()

        let text = "fixture" + UUID().uuidString.prefix(8).lowercased()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        question.tap()
        question.typeText(text)
        app.buttons["ask-submit"].tap()
        let online = app.buttons["Ask online"]
        XCTAssertTrue(online.waitForExistence(timeout: 20))
        online.tap()
        let queue = app.buttons["Queue for GPT"]
        XCTAssertTrue(queue.waitForExistence(timeout: 5))
        queue.tap()
        XCTAssertTrue(app.navigationBars["Confirm deferred question"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches["Allow metered connections"].value as? String, "0")
        let confirm = app.buttons["Queue question"]
        if !confirm.isHittable { app.swipeUp() }
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Ask online"].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        openProviders()
        let entry = app.staticTexts[text]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(app.staticTexts["Add the provider’s API key in Online providers to send this question."].exists)
        let cancel = app.buttons["Cancel request"]
        if !cancel.isHittable { app.swipeUp() }
        cancel.tap()
        app.buttons["Cancel deferred request"].tap()
        let remove = app.buttons["Remove queue entry"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        app.buttons["Remove from queue"].tap()
        XCTAssertTrue(app.navigationBars["Online providers"].waitForExistence(timeout: 5))
        XCTAssertFalse(entry.exists)
    }

    func testCopiesBookAndBasemapFromPairedDesktopKit() throws {
        guard let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_INVITATION"] else {
            throw XCTSkip("Start the desktop transfer fixture on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off"]
        app.launch()
        app.buttons["Desktop kit"].tap()
        let field = app.textFields["Desktop invitation link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(invitation)
        app.buttons["Connect and copy files"].tap()
        let map = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Copy desktop basemap")).firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 20))
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Tinfoil Kit Offline Starter")).firstMatch
        XCTAssertTrue(book.exists)
        book.tap()
        XCTAssertTrue(app.staticTexts["Book added to Library."].waitForExistence(timeout: 30))
        map.tap()
        XCTAssertTrue(app.staticTexts["Basemap added to Map."].waitForExistence(timeout: 45))
    }

    func testReviewsAndCopiesHouseholdFromPairedDesktopKit() throws {
        guard let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_HOUSEHOLD_INVITATION"] else {
            throw XCTSkip("Start the synthetic desktop household fixture on a fresh dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off", "-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.buttons["Desktop kit"].tap()
        let field = app.textFields["Desktop invitation link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(invitation)
        app.buttons["Connect and copy files"].tap()
        let review = app.buttons["Review household data"]
        XCTAssertTrue(review.waitForExistence(timeout: 20))
        review.tap()
        let copyScreen = app.navigationBars["Copy household data"]
        XCTAssertTrue(copyScreen.waitForExistence(timeout: 10))
        copyScreen.buttons["Cancel"].tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(copyScreen.waitForExistence(timeout: 10))
        app.buttons["Preview desktop notes"].tap()
        XCTAssertTrue(app.staticTexts["Meet at the library after the drill."].exists)
        XCTAssertTrue(app.staticTexts["Fixture home"].exists)
        copyScreen.buttons["Import selected"].tap()
        XCTAssertTrue(app.staticTexts["Desktop data added to Household."].waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        app.tabBars.buttons["Household"].tap()
        XCTAssertTrue(app.staticTexts["Fixture home"].waitForExistence(timeout: 5))
        let pin = app.staticTexts["Fixture library"]
        if !pin.isHittable { app.swipeUp() }
        XCTAssertTrue(pin.exists)
        XCTAssertEqual(app.textViews["Household notes"].value as? String, "Meet at the library after the drill.")
    }

    func testDesktopNotesDraftSurvivesRelaunchAndSavesAfterPairingAgain() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let invitation = environment["TINFOILKIT_TEST_DESKTOP_NOTES_INVITATION"] else {
            throw XCTSkip("Start the isolated desktop notes fixture with family editing enabled.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off", "-hasSeenOfflineStarterGuide", "YES"]
        let desktop = app.navigationBars["Desktop kit"]
        let edit = app.buttons["Edit desktop notes"]
        let resume = app.buttons.matching(identifier: "desktop-resume-notes-draft").firstMatch
        let navigation = app.navigationBars["Desktop notes"]
        let editor = app.textViews["Desktop notes"]
        let save = navigation.buttons["Save"]
        let done = navigation.buttons["Done"]
        let addition = " Offline draft " + String(UUID().uuidString.prefix(8))

        func openDesktop() {
            let entry = app.buttons["Desktop kit"]
            XCTAssertTrue(entry.waitForExistence(timeout: 10))
            entry.tap()
            XCTAssertTrue(desktop.waitForExistence(timeout: 5))
        }

        func pair() {
            let field = app.textFields["Desktop invitation link"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(invitation)
            app.buttons["Connect and copy files"].tap()
            XCTAssertTrue(edit.waitForExistence(timeout: 20))
        }

        app.launch()
        openDesktop()
        XCTAssertFalse(resume.exists, "Use a fresh synthetic desktop identity.")
        pair()
        edit.tap()
        XCTAssertTrue(navigation.waitForExistence(timeout: 5))
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText(addition)
        let draft = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(draft.contains(addition))
        done.tap()
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))

        app.terminate()
        app.launch()
        openDesktop()
        XCTAssertFalse(edit.exists, "The new session must begin without a paired connection.")
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, draft)
        XCTAssertFalse(save.isEnabled)
        done.tap()
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))

        pair()
        edit.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, draft)
        if let concurrentEdit = environment["TFK_TEST_DESKTOP_NOTES_CONFLICT_TEXT"] {
            let keep = app.buttons["Keep my draft"]
            XCTAssertTrue(keep.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts[concurrentEdit].exists)
            XCTAssertFalse(save.isEnabled)
            keep.tap()
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: save)
        wait(for: [enabled], timeout: 10)
        save.tap()
        XCTAssertTrue(app.staticTexts["Saved to desktop kit"].waitForExistence(timeout: 15))
        done.tap()
        XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))
        XCTAssertFalse(resume.exists, "A successful desktop save must clear the local draft.")

        edit.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, draft, "Reopening reads the saved notes from the desktop.")
        done.tap()
    }

    func testAddsAndRemovesADesktopPin() throws {
        guard let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_PLACES_INVITATION"] else {
            throw XCTSkip("Start the isolated desktop places fixture with family editing enabled.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off", "-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.buttons["Desktop kit"].tap()
        let field = app.textFields["Desktop invitation link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(invitation)
        app.buttons["Connect and copy files"].tap()
        let editor = app.buttons["Edit desktop places"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20))
        editor.tap()
        let add = app.buttons["Add desktop pin"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let name = "UI test pin " + String(UUID().uuidString.prefix(8))
        let nameField = app.textFields["Name"]
        nameField.tap()
        nameField.typeText(name)
        let coordinates = app.textFields["Latitude and longitude"]
        coordinates.tap()
        coordinates.typeText("47.61, -122.33")
        app.navigationBars["Desktop pin"].buttons["Save"].tap()
        let pin = app.staticTexts[name]
        XCTAssertTrue(pin.waitForExistence(timeout: 15))
        pin.tap()
        let delete = app.buttons["Delete desktop pin"]
        if !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.buttons["Delete from desktop kit"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertFalse(pin.exists)
    }

    func testDesktopPlaceDraftSurvivesRelaunchAndSavesAfterPairingAgain() throws {
        guard let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_PLACE_DRAFT_INVITATION"] else {
            throw XCTSkip("Start the isolated desktop places fixture with family editing enabled.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off", "-hasSeenOfflineStarterGuide", "YES"]
        let desktop = app.navigationBars["Desktop kit"]
        let places = app.navigationBars["Desktop places"]
        let editor = app.navigationBars["Desktop pin"]
        let edit = app.buttons["Edit desktop places"]
        let add = app.buttons["Add desktop pin"]
        let resume = app.buttons.matching(identifier: "desktop-resume-place-draft").firstMatch
        let save = editor.buttons["Save"]
        let nameField = app.textFields["Name"]
        let coordinates = app.textFields["Latitude and longitude"]
        let note = app.descendants(matching: .any)["desktop-place-note"].firstMatch
        let name = "UI draft pin " + String(UUID().uuidString.prefix(8))
        let coordinateText = "47.61, -122.33"
        let noteText = "Use the north entrance."
        let pinRows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                        "desktop-saved-pin-", name))
        let pin = pinRows.firstMatch

        func openDesktop() {
            let entry = app.buttons["Desktop kit"]
            XCTAssertTrue(entry.waitForExistence(timeout: 10))
            entry.tap()
            XCTAssertTrue(desktop.waitForExistence(timeout: 5))
        }

        func pair() {
            let field = app.textFields["Desktop invitation link"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(invitation)
            app.buttons["Connect and copy files"].tap()
            XCTAssertTrue(edit.waitForExistence(timeout: 20))
        }

        func openPlaces() {
            edit.tap()
            XCTAssertTrue(add.waitForExistence(timeout: 10))
        }

        func resumeDraft() {
            for _ in 0..<4 where !resume.isHittable { app.swipeUp() }
            XCTAssertTrue(resume.waitForExistence(timeout: 5))
            resume.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
        }

        app.launch()
        openDesktop()
        XCTAssertFalse(resume.exists, "Use a fresh simulator draft store.")
        pair()
        openPlaces()
        add.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        coordinates.tap()
        coordinates.typeText(coordinateText)
        note.tap()
        note.typeText(noteText)
        editor.buttons["Done"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        app.terminate()
        app.launch()
        openDesktop()
        XCTAssertFalse(edit.exists, "The new session must begin without a paired connection.")
        resumeDraft()
        XCTAssertEqual(nameField.value as? String, name)
        XCTAssertEqual(coordinates.value as? String, coordinateText)
        XCTAssertEqual(note.value as? String, noteText)
        XCTAssertFalse(save.isEnabled)
        editor.buttons["Done"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        pair()
        openPlaces()
        XCTAssertFalse(pin.exists, "Keeping a draft on the phone must leave the desktop unchanged.")
        places.buttons["Done"].tap()
        XCTAssertTrue(places.waitForNonExistence(timeout: 5))
        resumeDraft()
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 15))
        XCTAssertFalse(resume.exists, "A successful desktop save must clear the local draft.")

        openPlaces()
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        XCTAssertEqual(pinRows.count, 1)
        pin.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, noteText)
        let delete = app.buttons["Delete desktop pin"]
        if !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.buttons["Delete from desktop kit"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertFalse(pin.exists)
    }

    func testCopiesSelectedMapAreaFromPairedDesktopKit() throws {
        guard let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_INVITATION"] else {
            throw XCTSkip("Start the desktop transfer fixture with Seattle detail on a dedicated simulator.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off", "-lastOfflineMapPosition", "47.6062,-122.3321,12"]
        app.launch()
        app.buttons["Desktop kit"].tap()
        let field = app.textFields["Desktop invitation link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(invitation)
        app.buttons["Connect and copy files"].tap()
        let smallerArea = app.buttons["Choose a smaller map area"]
        XCTAssertTrue(smallerArea.waitForExistence(timeout: 20))
        smallerArea.tap()
        XCTAssertTrue(app.navigationBars["Choose map area"].waitForExistence(timeout: 10))
        app.segmentedControls["desktop-map-area-size"].buttons["5 km"].tap()
        let copy = app.buttons["desktop-map-area-copy"]
        for _ in 0..<4 where !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(copy.isEnabled)
        copy.tap()
        XCTAssertTrue(app.staticTexts["Selected area added to Map."].waitForExistence(timeout: 120))
        app.navigationBars["Desktop kit"].buttons.firstMatch.tap()
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "5 km map"))
            .firstMatch.waitForExistence(timeout: 15))
    }

    func testOfflineChatOpensFromAskOptions() {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        XCTAssertTrue(app.buttons["Dictate question"].waitForExistence(timeout: 10))
        let options = app.buttons["Ask options"]
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        app.buttons["Offline Chat"].tap()
        XCTAssertTrue(app.navigationBars["Offline Chat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["On-device model unavailable"].exists ||
                      app.descendants(matching: .any)["Message"].firstMatch.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Ask"].exists)
        options.tap()
        let model = app.buttons["Offline model"]
        if model.exists {
            model.tap()
            XCTAssertTrue(app.navigationBars["Offline model"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["offline-model-name"].firstMatch.exists)
            app.buttons["Done"].tap()
        }
    }

    func testInstallsBundledStarterAndOpensAnIndexedChapter() throws {
        let app = XCUIApplication()
        app.launch()
        let starter = app.staticTexts["Tinfoil Kit Offline Starter"]
        if !starter.exists {
            let contentPacks = app.buttons["Content packs"]
            XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
            contentPacks.tap()
            let install = app.buttons["Install bundled copy"]
            for _ in 0..<5 where !install.exists { app.swipeUp(velocity: .slow) }
            guard install.exists else {
                throw XCTSkip("Use the standard profile, which seeds the starter archive.")
            }
            install.tap()
            XCTAssertTrue(app.staticTexts["Installed"].firstMatch.waitForExistence(timeout: 15))
            app.navigationBars["Content packs"].buttons.firstMatch.tap()
        }
        XCTAssertTrue(starter.waitForExistence(timeout: 10))
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("aftershocks")
        let result = app.staticTexts["Earthquake safety and local updates"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        result.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        let documents = app.buttons["PDF documents"]
        XCTAssertTrue(documents.waitForExistence(timeout: 5))
        documents.tap()
        XCTAssertTrue(app.staticTexts["No PDF documents"].waitForExistence(timeout: 5))
    }

    func testPublisherSearchOpensFromContentPacks() {
        let app = XCUIApplication()
        app.launch()
        let contentPacks = app.buttons["Content packs"]
        XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
        contentPacks.tap()
        app.buttons["Find publisher books"].tap()
        XCTAssertTrue(app.navigationBars["Find publisher books"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Book title or topic"].exists)
        XCTAssertFalse(app.buttons["Search Kiwix"].isEnabled)
    }

    func testLocalCatalogSearchFindsTheNewPackAndRestoresPresetsWhenCleared() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        let contentPacks = app.buttons["Content packs"]
        XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
        contentPacks.tap()

        let search = app.searchFields["Search catalog packs"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        let query = "vehicle maintenance"
        search.typeText(query)
        XCTAssertTrue(app.staticTexts["Vehicle Repair Q&A"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Download all"].exists)
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: query.count))
        XCTAssertTrue(app.buttons["Download all"].waitForExistence(timeout: 8))
    }

    func testUnmatchedCatalogSearchPrefillsKiwixWithoutStartingARequest() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        let contentPacks = app.buttons["Content packs"]
        XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
        contentPacks.tap()

        let search = app.searchFields["Search catalog packs"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        let query = "qzxvbnm"
        search.typeText(query)
        XCTAssertTrue(app.staticTexts["No catalog packs match."].waitForExistence(timeout: 8))
        app.buttons["Continue in Kiwix"].tap()

        XCTAssertTrue(app.navigationBars["Find publisher books"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["Book title or topic"].value as? String, query)
        XCTAssertTrue(app.buttons["Search Kiwix"].isEnabled)
        XCTAssertFalse(app.buttons["Cancel search"].exists)
        XCTAssertFalse(app.staticTexts["Publisher results"].exists)
    }

    func testCheckInstalledBooksOpensFromContentPacks() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        let contentPacks = app.buttons["Content packs"]
        XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
        contentPacks.tap()
        let updateCheck = app.buttons["Check installed books for updates"]
        XCTAssertTrue(updateCheck.waitForExistence(timeout: 5))
        updateCheck.tap()
        XCTAssertTrue(app.navigationBars["Book updates"].waitForExistence(timeout: 5))
        let check = app.buttons["Check now"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()

        if let title = ProcessInfo.processInfo.environment["TFK_TEST_INSTALLED_UPDATE_TITLE"] {
            let edition = app.buttons.containing(.staticText, identifier: title).firstMatch
            XCTAssertTrue(edition.waitForExistence(timeout: 45))
            edition.tap()
            let metadata = app.buttons["Check publisher file"]
            XCTAssertTrue(metadata.waitForExistence(timeout: 5))
            metadata.tap()
            let download = app.buttons["Download update"]
            XCTAssertTrue(download.waitForExistence(timeout: 35))
            XCTAssertTrue(download.isEnabled)
            return
        }

        let outcome = app.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@", [
                "Cancel check", "No installed books support an online edition check.",
                "Kiwix returned no newer editions.", "Newer editions", "Couldn’t check"
            ]
        )).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 10))
        let cancel = app.buttons["Cancel check"]
        if cancel.exists {
            cancel.tap()
            XCTAssertTrue(check.waitForExistence(timeout: 10))
        }
    }

    func testCatalogUpdateCanBeReviewedBeforeCheckingKiwix() throws {
        guard let editionKey = ProcessInfo.processInfo.environment["TFK_TEST_CATALOG_UPDATE_EDITION_KEY"] else {
            throw XCTSkip("Stage an older installed edition with a pinned catalog replacement.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        let contentPacks = app.buttons["Content packs"]
        XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
        contentPacks.tap()
        let updateCheck = app.buttons["Check installed books for updates"]
        XCTAssertTrue(updateCheck.waitForExistence(timeout: 5))
        updateCheck.tap()
        let offer = app.buttons["catalog-update-\(editionKey)"]
        XCTAssertTrue(offer.waitForExistence(timeout: 10), app.debugDescription)
        offer.tap()
        let dialog = app.sheets["Update offline archive?"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(dialog.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "over Wi-Fi")).firstMatch.exists)
        dialog.buttons["Cancel"].tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
    }

    func testCatalogPackCanCheckForNewerPublisherEditions() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Content packs"].tap()
        let link = app.buttons["Find newer publisher editions"].firstMatch
        if !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.navigationBars["Newer editions"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Check Kiwix for newer editions"].isEnabled)
    }

    func testOfflineAskQuoteOpensItsPDFWithoutAModel() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        guard app.staticTexts["Offline Ask PDF Fixture"].waitForExistence(timeout: 8) else {
            throw XCTSkip("Stage the synthetic PDF fixture as an installed Library archive.")
        }
        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText("ceramic filtration protozoa")
        app.buttons["ask-submit"].tap()

        let quote = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ask-quote-")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Ceramic filtration"))
            .firstMatch.exists)
        quote.tap()
        XCTAssertTrue(app.buttons["Find in document"].waitForExistence(timeout: 10))
    }

    func testAskUsesRelatedModelQueriesAndSearchStaysLiteral() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "YES"]
        app.launchEnvironment["TFK_TEST_LIBRARY_QUERY_RESPONSE"] = "ceramic filtration protozoa"
        app.launch()
        guard app.staticTexts["Offline Ask PDF Fixture"].waitForExistence(timeout: 8) else {
            throw XCTSkip("Stage the synthetic PDF fixture as an installed Library archive.")
        }
        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText("qzxvbnm")
        app.buttons["Search"].tap()
        XCTAssertTrue(app.staticTexts["No matching passages. Try other terms."].waitForExistence(timeout: 24))
        app.buttons["ask-submit"].tap()

        let result = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Ceramic filtration")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 18))
        result.tap()
        XCTAssertTrue(app.buttons["Find in document"].waitForExistence(timeout: 10))
    }

    func testLocalAskHistoryReopensPDFAndContinuesAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO", "-mapDownloadPolicy", "off"]
        app.launch()
        guard app.staticTexts["Offline Ask PDF Fixture"].waitForExistence(timeout: 8) else {
            throw XCTSkip("Stage the synthetic PDF fixture as an installed Library archive.")
        }
        let original = "ceramic filtration protozoa"
        let followUp = "ceramic filtration removes protozoa"
        func ask(_ text: String) {
            let field = app.descendants(matching: .any)["ask-question"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText(text)
            app.buttons["ask-submit"].tap()
            XCTAssertTrue(app.staticTexts["Quotes from saved sources"].waitForExistence(timeout: 20))
        }
        func openHistory() {
            let options = app.buttons["Ask options"]
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: options)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
            options.tap()
            app.buttons["Ask history"].tap()
            XCTAssertTrue(app.navigationBars["Ask history"].waitForExistence(timeout: 8))
            let row = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH %@", "ask-history-thread-"
            )).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts[original].exists)
        }
        app.tabBars.buttons["Ask"].tap()
        ask(original)
        XCTAssertTrue(app.descendants(matching: .any)["ask-active-conversation"].firstMatch.waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        openHistory()
        app.descendants(matching: .any)["ask-history-source"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Find in document"].waitForExistence(timeout: 10))
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 8))
        app.buttons["ask-history-continue"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["ask-active-conversation"].firstMatch.waitForExistence(timeout: 8))
        ask(followUp)
        openHistory()
        for _ in 0..<3 where !app.staticTexts[followUp].isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts[followUp].exists)
    }

    func testWaterOutageAsksForTheServiceArea() {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText("How long does our water supply work in a power outage?")
        XCTAssertTrue(app.textFields["Water utility or service area"].exists)
        app.buttons["ask-dismiss-keyboard"].tap()
        app.buttons["ask-submit"].tap()
        XCTAssertTrue(app.staticTexts["Enter your water utility or service area to look for a local estimate."]
            .waitForExistence(timeout: 25))
    }

    func testNearbyServiceOpensTheClosestInstalledPlaceOnMap() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO", "-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText("Where is the nearest hospital?")
        app.buttons["ask-submit"].tap()

        let central = app.staticTexts["Central Hospital"]
        guard central.waitForExistence(timeout: 8) else {
            if app.buttons["Open Map"].exists {
                throw XCTSkip("Install the synthetic regional place index and set the test Home before running.")
            }
            XCTFail("Expected the closest hospital from the synthetic place index.")
            return
        }
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'distance from Home'"))
            .firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["Open in Google Maps"].firstMatch.exists)
        app.buttons["Show on map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        XCTAssertTrue(app.navigationBars["Map"].waitForExistence(timeout: 8))
        XCTAssertTrue(central.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Open in Google Maps"].firstMatch.exists)
    }

    func testMapFindsServicesAroundAnExplicitPoint() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TFK_TEST_REGIONAL_PLACES"] == "1",
                          "Install the synthetic regional place index on the dedicated simulator.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off",
                               "-lastOfflineMapPosition", "47.641,-122.330,13"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }

        XCTAssertTrue(app.buttons["Installed place data"].waitForExistence(timeout: 10))
        let savedPlaces = app.buttons["Saved places"]
        XCTAssertTrue(savedPlaces.waitForExistence(timeout: 10))
        savedPlaces.tap()
        app.buttons["Save map center"].tap()
        app.buttons["Find services near here"].tap()
        let category = app.buttons["Hospital"]
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        let north = app.staticTexts["North Hospital"]
        let central = app.staticTexts["Central Hospital"]
        XCTAssertTrue(north.waitForExistence(timeout: 10))
        XCTAssertTrue(central.exists)
        XCTAssertLessThan(north.frame.minY, central.frame.minY)
        north.tap()
        XCTAssertTrue(app.navigationBars["Map"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["North Hospital"].exists)
    }

    func testAskRoutesBetweenTwoInstalledPlaces() throws {
        try requireWashingtonMapFixture()
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO", "-mapDownloadPolicy", "off"]
        app.launch()
        submitMapQuestion("Walk from Georgetown Waterfront Park to 1735 North Lynn Street", in: app)

        XCTAssertTrue(app.staticTexts["Directions from Georgetown Waterfront Park"].waitForExistence(timeout: 10))
        let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Walking to 1735 North Lynn Street")).firstMatch
        XCTAssertTrue(choice.exists)
        choice.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let steps = app.buttons["Route steps"]
        XCTAssertTrue(steps.waitForExistence(timeout: 15))
        steps.tap()
        XCTAssertTrue(app.navigationBars["Route steps"].waitForExistence(timeout: 5))
    }

    func testAskShowsAnInstalledPlaceOnMap() throws {
        try requireWashingtonMapFixture()
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO", "-mapDownloadPolicy", "off"]
        app.launch()
        submitMapQuestion("Show Georgetown Waterfront Park on the map", in: app)
        let place = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Georgetown Waterfront Park")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 10))
        place.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        XCTAssertTrue(app.navigationBars["Map"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Georgetown Waterfront Park"].exists)
    }

    func testAskUsesValidatedModelRouteWithInstalledPlaces() throws {
        try requireWashingtonMapFixture()
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "YES", "-mapDownloadPolicy", "off"]
        app.launchEnvironment["TFK_TEST_MAP_INTERPRETATION_RESPONSE"] =
            #"{"action":"route","origin":"Georgetown Waterfront Park","destination":"1735 North Lynn Street","mode":"walking"}"#
        app.launch()
        submitMapQuestion("Can you plot a walking route from Georgetown Waterfront Park to 1735 North Lynn Street?", in: app)
        XCTAssertTrue(app.staticTexts["Directions from Georgetown Waterfront Park"].waitForExistence(timeout: 10))
        let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Walking to 1735 North Lynn Street")).firstMatch
        XCTAssertTrue(choice.exists)
        choice.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        XCTAssertTrue(app.buttons["Route steps"].waitForExistence(timeout: 15))
    }

    func testAskUsesValidatedModelServiceAtAnExplicitOrigin() throws {
        try requireWashingtonMapFixture()
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "YES", "-mapDownloadPolicy", "off"]
        app.launchEnvironment["TFK_TEST_MAP_INTERPRETATION_RESPONSE"] =
            #"{"action":"nearby","service":"hospital","origin":"7117 Arlington Road"}"#
        app.launch()
        submitMapQuestion("Which hospital is closest to 7117 Arlington Road?", in: app)
        let showMap = app.buttons["Show on map"]
        XCTAssertTrue(showMap.waitForExistence(timeout: 10))
        let distance = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "straight-line distance from 7117 Arlington Road"
        )).firstMatch
        XCTAssertTrue(distance.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Drive from")).firstMatch.exists)
    }

    private func requireWashingtonMapFixture() throws {
        guard ProcessInfo.processInfo.environment["TFK_TEST_ASK_WASHINGTON_REGION"] == "1" else {
            throw XCTSkip("Install the Washington, DC regional bundle in the dedicated simulator first.")
        }
    }

    private func submitMapQuestion(_ text: String, in app: XCUIApplication) {
        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText(text)
        app.buttons["ask-dismiss-keyboard"].tap()
        app.buttons["ask-submit"].tap()
    }

    func testAskCoordinatesOfferBothModesAndOpenDrivingSteps() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO", "-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText("Directions to 47.50003, -122.0035")
        app.buttons["ask-dismiss-keyboard"].tap()
        app.buttons["ask-submit"].tap()

        let driving = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Driving to 47.500030")).firstMatch
        guard driving.waitForExistence(timeout: 5) else {
            if app.buttons["Open Map"].exists {
                throw XCTSkip("Set Home to the east endpoint of the synthetic routing graph first.")
            }
            XCTFail("Expected a driving choice for the entered coordinates.")
            return
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Walking to 47.500030"))
            .firstMatch.exists)
        driving.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let steps = app.buttons["Route steps"]
        XCTAssertTrue(steps.waitForExistence(timeout: 15), "Install the synthetic routing graph before this check.")
        let spoken = app.buttons["Start spoken directions"]
        XCTAssertTrue(spoken.waitForExistence(timeout: 5))
        spoken.tap()
        let stop = app.buttons["Stop spoken directions"]
        if stop.waitForExistence(timeout: 3) {
            stop.tap()
            XCTAssertTrue(spoken.exists)
        } else {
            XCTAssertTrue(app.staticTexts["Allow location access to hear directions."].exists)
        }
        steps.tap()
        XCTAssertTrue(app.navigationBars["Route steps"].waitForExistence(timeout: 5))
    }

    func testHouseholdNotesSurviveSwitchingTabsAndRelaunch() {
        let app = XCUIApplication()
        let tab = app.tabBars.buttons["Household"]
        let editor = app.textViews["Household notes"]
        let note = "Household fixture " + UUID().uuidString
        app.launch()

        tab.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("\n" + note)
        app.tabBars.buttons["Library"].tap()

        app.terminate()
        app.launch()
        tab.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains(note) == true)
    }

    func testLibraryCatalogAndRegionalMap() {
        let app = XCUIApplication()
        app.launchArguments = ["-lastOfflineMapPosition", "default"]
        app.launch()

        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10))
        app.buttons["Content packs"].tap()
        XCTAssertTrue(app.buttons["Download all"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Download Recommended"].exists)
        XCTAssertTrue(app.staticTexts["Essentials"].waitForExistence(timeout: 5))
        let packTitles = [
            "Water Treatment Library", "Appropedia", "Field Medicine Library",
            "Simple English Wikipedia", "Wikipedia Climate Change", "Wikipedia Chemistry"
        ]
        for title in packTitles {
            let label = app.staticTexts[title]
            for _ in 0..<4 where !label.exists { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(label.exists, "Missing content pack: \(title)")
        }

        let downloadOptions = app.buttons["Download options"].firstMatch
        XCTAssertTrue(downloadOptions.waitForExistence(timeout: 5))
        downloadOptions.tap()
        app.buttons["Allow cellular data…"].tap()
        XCTAssertTrue(app.buttons["Allow cellular data"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()

        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        XCTAssertTrue(app.staticTexts["Seattle area"].waitForExistence(timeout: 10))
        let attribution = app.descendants(matching: .any)["© OpenStreetMap contributors"].firstMatch
        XCTAssertTrue(attribution.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Seattle offline map"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Import map data"].tap()
        app.buttons["Installed basemaps"].tap()
        XCTAssertTrue(app.navigationBars["Installed basemaps"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Seattle area"].exists)
        app.buttons["Done"].tap()
        app.buttons["Import map data"].tap()
        app.buttons["Installed place data"].tap()
        XCTAssertTrue(app.navigationBars["Installed place data"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Import map data"].tap()
        app.buttons["Installed routing packs"].tap()
        XCTAssertTrue(app.navigationBars["Installed routing packs"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["Import map data"].tap()
        app.buttons["Map downloads"].tap()
        XCTAssertTrue(app.navigationBars["Map downloads"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Clear saved tiles"].exists)
    }

    func testMapDownloadsCanReviewSavingTheVisibleAreaWithAutomaticDownloadsOff() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off",
                               "-lastOfflineMapPosition", "47.6062,-122.3321,14"]
        app.launch()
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
        XCTAssertTrue(app.staticTexts["Tiles to check"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Save visible area"].isEnabled)
        XCTAssertFalse(app.buttons["Pause area download"].exists)
    }

    func testMapDistanceUnitsPersistAcrossRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off"]

        func openDistanceUnits() {
            app.tabBars.buttons["Map"].tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let denyLocation = springboard.alerts.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
            ).firstMatch
            if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
            let menu = app.buttons["Import map data"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            app.buttons["Distance units"].tap()
            XCTAssertTrue(app.navigationBars["Distance units"].waitForExistence(timeout: 5))
        }

        app.launch()
        openDistanceUnits()
        let choices = ["automatic", "metric", "imperial"].map { app.buttons["map-distance-\($0)"] }
        let original = try XCTUnwrap(choices.first(where: { $0.isSelected }))
        let newChoice = try XCTUnwrap(choices.first(where: { !$0.isSelected }))
        newChoice.tap()
        XCTAssertTrue(newChoice.isSelected)
        app.terminate()
        app.launch()
        openDistanceUnits()
        XCTAssertTrue(newChoice.isSelected)
        original.tap()
    }

    func testDirectionsLanguagePersistsAcrossRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off"]

        func openLanguagePicker() {
            app.tabBars.buttons["Map"].tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let denyLocation = springboard.alerts.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
            ).firstMatch
            if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
            let menu = app.buttons["Import map data"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            app.buttons["Directions language"].tap()
            XCTAssertTrue(app.navigationBars["Directions language"].waitForExistence(timeout: 5))
        }

        func frenchChoice() -> XCUIElement {
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText("French")
            let french = app.buttons["route-language-fr-FR"]
            XCTAssertTrue(french.waitForExistence(timeout: 5))
            return french
        }

        app.launch()
        openLanguagePicker()
        let french = frenchChoice()
        french.tap()
        XCTAssertTrue(french.isSelected)
        app.terminate()
        app.launch()
        openLanguagePicker()
        XCTAssertTrue(frenchChoice().isSelected)
        let clear = app.buttons["Clear text"]
        if clear.exists { clear.tap() }
        else { app.buttons["Cancel"].tap() }
        app.buttons["route-language-automatic"].tap()
    }

    func testMapSymbolsLegendOpensFromMap() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let menu = app.buttons["Import map data"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        app.buttons["Map symbols"].tap()
        let legend = app.navigationBars["Map symbols"]
        XCTAssertTrue(legend.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Medical care"].exists)
        let shelter = app.staticTexts["Mapped shelter"]
        for _ in 0..<3 where !shelter.isHittable { app.swipeUp() }
        XCTAssertTrue(shelter.exists)
        legend.buttons["Done"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
    }

    func testBasemapCoverageOverlayCanBeShownAndHidden() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let menu = app.buttons["Import map data"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        app.buttons["Show basemap coverage"].tap()
        let coverage = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Installed basemap coverage'")
        ).firstMatch
        XCTAssertTrue(coverage.waitForExistence(timeout: 10))
        menu.tap()
        app.buttons["Hide basemap coverage"].tap()
        XCTAssertFalse(coverage.exists)
    }

    func testCompleteWikipediaEditionsAreListedInContentPacks() {
        let app = XCUIApplication()
        app.launch()
        let contentPacks = app.buttons["Content packs"]
        XCTAssertTrue(contentPacks.waitForExistence(timeout: 10))
        contentPacks.tap()
        for title in ["Complete English Wikipedia", "Complete English Wikipedia (text only)"] {
            let label = app.staticTexts[title].firstMatch
            for _ in 0..<8 where !label.exists { app.swipeUp(velocity: .fast) }
            XCTAssertTrue(label.exists, "Expected \(title) in the Extended library.")
        }
    }

    func testSeattleWalkingPreview() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let places = app.buttons["Search places"]
        XCTAssertTrue(places.waitForExistence(timeout: 10))
        places.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Pike Place")
        let market = app.staticTexts["Pike Place Market"].firstMatch
        XCTAssertTrue(market.waitForExistence(timeout: 8))
        market.tap()
        let start = app.buttons["Start walk here"]
        guard start.waitForExistence(timeout: 6) else {
            throw XCTSkip("Build the Seattle walking graph to test walking previews")
        }
        start.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Seattle Aquarium")
        let aquarium = app.staticTexts["Seattle Aquarium"].firstMatch
        XCTAssertTrue(aquarium.waitForExistence(timeout: 8))
        aquarium.tap()
        let route = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Walking preview'")).firstMatch
        XCTAssertTrue(route.waitForExistence(timeout: 12))
    }

    func testImportsAndRemovesRegionalBundleFromFiles() throws {
        try verifyRegionalBundleFromFiles(folderName: "Synthetic Regional Fixture", region: "Routing test fixture")
    }

    func testExportsPublishedRegionalBundleToFiles() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TFK_TEST_REGIONAL_FILES_EXPORT"] == "1",
                          "Stage the published Portland bundle and an export destination in the dedicated simulator.")
        try verifyRegionalBundleFromFiles(folderName: "Portable Portland Fixture", region: "Portland area",
                                          export: (destination: "Portable Export Destination", edition: "portland-2026-11-21"))
    }

    func testImportsAndExportsOfflineKitThroughFiles() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Use the dedicated simulator for portable kit fixture installs.")
        #else
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TFK_TEST_PORTABLE_KIT_FILES"] == "1",
                          "Stage Portable Mixed Fixture and Portable Export Destination in the simulator's Documents folder.")
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES", "-mapDownloadPolicy", "off"]
        app.launchEnvironment["TFK_TEST_FILES_START_IN_DOCUMENTS"] = "1"
        app.launch()
        app.tabBars.buttons["Library"].tap()

        let readiness = app.buttons["Offline readiness"]
        XCTAssertTrue(readiness.waitForExistence(timeout: 10))
        readiness.tap()
        let setupButton = app.buttons["Set up offline"]
        XCTAssertTrue(setupButton.waitForExistence(timeout: 8))
        setupButton.tap()
        let setup = app.navigationBars["Offline setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))

        let installKit = app.buttons["Install offline kit from Files"]
        XCTAssertTrue(installKit.waitForExistence(timeout: 8))
        installKit.tap()
        let chooseFolder = app.buttons["Choose folder"]
        XCTAssertTrue(chooseFolder.waitForExistence(timeout: 8))
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: chooseFolder)], timeout: 10)
        chooseFolder.tap()
        try pickRegionalFolder("Portable Mixed Fixture", marker: "Portland Bundle", requiresFixture: true, in: app)

        let starterTitle = "Tinfoil Kit Offline Starter"
        let regionTitle = "Portland area"
        let starter = portableKitToggle(starterTitle, in: app)
        let portland = portableKitToggle(regionTitle, in: app)
        XCTAssertTrue(starter.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(portland.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(portland.isEnabled, "Remove the previous fixture Portland edition before running this test.")
        let expectedInstalls = starter.isEnabled ? 2 : 1
        let install = app.buttons["Install selected content"]
        for _ in 0..<3 where !install.isHittable { app.swipeUp() }
        XCTAssertTrue(install.isEnabled)
        install.tap()
        let completed = app.staticTexts["Installed \(expectedInstalls) of \(expectedInstalls) selected items."]
        XCTAssertTrue(completed.waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertFalse(portland.isEnabled)
        XCTAssertFalse(starter.isEnabled)

        app.navigationBars["Install from Files"].buttons.firstMatch.tap()
        let exportKit = app.buttons["Export offline kit to Files"]
        XCTAssertTrue(exportKit.waitForExistence(timeout: 8))
        exportKit.tap()
        XCTAssertTrue(portableKitToggle(starterTitle, in: app).waitForExistence(timeout: 12), app.debugDescription)
        let exportPortland = portableKitToggle(regionTitle, in: app)
        XCTAssertTrue(exportPortland.waitForExistence(timeout: 8), app.debugDescription)
        let preset = app.buttons["Copy preset"]
        XCTAssertTrue(preset.waitForExistence(timeout: 8), app.debugDescription)
        preset.tap()
        app.buttons["Essentials"].tap()
        XCTAssertEqual(exportPortland.value as? String, "0")
        preset.tap()
        app.buttons["Essentials + maps"].tap()
        XCTAssertEqual(exportPortland.value as? String, "1")
        let chooseDestination = app.buttons["Choose destination"]
        for _ in 0..<4 where !chooseDestination.isHittable { app.swipeUp() }
        XCTAssertTrue(chooseDestination.isEnabled)
        chooseDestination.tap()
        try pickRegionalFolder("Portable Export Destination", marker: "keep", requiresFixture: true, in: app)
        let confirmExport = app.buttons["Export kit"]
        XCTAssertTrue(confirmExport.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Kit size")).firstMatch.exists)
        let saved = app.alerts["Offline kit saved"]
        XCTAssertFalse(saved.exists, "Selecting a destination should leave the export ready for review.")
        for _ in 0..<4 where !confirmExport.isHittable { app.swipeUp() }
        XCTAssertTrue(confirmExport.isEnabled)
        confirmExport.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertTrue(saved.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("Tinfoil Kit Offline Kit") })
        saved.buttons["OK"].tap()

        app.navigationBars["Export offline kit"].buttons.firstMatch.tap()
        setup.buttons["Done"].tap()
        app.navigationBars["Offline readiness"].buttons.firstMatch.tap()
        removePortablePortlandFixture(from: app)
        #endif
    }

    private func portableKitToggle(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func removePortablePortlandFixture(from app: XCUIApplication) {
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let mapMenu = app.buttons["Import map data"]
        XCTAssertTrue(mapMenu.waitForExistence(timeout: 10))
        mapMenu.tap()
        app.buttons["Installed regional bundles"].tap()
        let installed = app.staticTexts["Portland area"]
        XCTAssertTrue(installed.waitForExistence(timeout: 8))
        removeRegionalBundle("Portland area", in: app)
    }

    func testImportsAndRemovesRegionalBasemapFromFiles() throws {
        try verifyRegionalBundleFromFiles(folderName: "Synthetic Regional Map Fixture", region: "Synthetic region",
                                          attribution: "Tinfoil Kit synthetic basemap fixture")
    }

    func testNamedRegionalCatalogDownloadResumesAfterRelaunch() throws {
        struct Fixture: Decodable {
            let url: String
            let sha256: String
            let downloadByteCount: Int64
        }

        guard let configuration = ProcessInfo.processInfo.environment["TINFOILKIT_REGIONAL_CATALOG_FIXTURE"] else {
            throw XCTSkip("Pass the local HTTPS configuration in TEST_RUNNER_TINFOILKIT_REGIONAL_CATALOG_FIXTURE.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(configuration.utf8))
        let app = XCUIApplication()
        app.launchArguments = [
            "-mapDownloadPolicy", "off",
            "-regionalCatalogFixtureURL", fixture.url,
            "-regionalCatalogFixtureSHA256", fixture.sha256,
            "-regionalCatalogFixtureBytes", String(fixture.downloadByteCount)
        ]
        app.launch()
        openRegionalDownload(in: app)

        let regionButton = app.buttons["regional-catalog-synthetic-regional-fixture"]
        XCTAssertTrue(regionButton.waitForExistence(timeout: 8), "Expected the named fixture in the regional catalog.")
        regionButton.tap()
        let review = app.buttons["Review download"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertTrue(review.isEnabled)
        let size = fixture.downloadByteCount.formatted(.byteCount(style: .file))
        let downloadSize = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value == %@", size, size)
        ).firstMatch
        XCTAssertTrue(downloadSize.exists)
        let start = app.buttons["Download and install"]
        XCTAssertFalse(start.exists, "Selecting a region should leave manifest review to the user.")
        review.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 15), "Expected the verified fixture manifest to be ready to install.")
        let edition = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "fixture-v1")).firstMatch
        XCTAssertTrue(edition.exists)

        start.tap()
        let resume = app.buttons["Resume download"]
        XCTAssertTrue(resume.waitForExistence(timeout: 30), "The fixture should interrupt the first place-data transfer.")
        app.terminate()
        app.launch()
        openRegionalDownload(in: app)
        XCTAssertTrue(resume.waitForExistence(timeout: 8), "The interrupted download should take precedence over the catalog.")
        XCTAssertFalse(regionButton.exists)
        let network = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value == %@", "Wi-Fi only", "Wi-Fi only")
        ).firstMatch
        XCTAssertTrue(network.exists)
        resume.tap()

        let credit = app.descendants(matching: .any)["Tinfoil Kit synthetic basemap fixture"].firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 20), "Expected the resumed bundle to install and show its basemap.")
        app.terminate()
        app.launchArguments = ["-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(credit.waitForExistence(timeout: 15), "Expected the installed basemap after a cold launch.")
        for mode in ["Walking", "Driving"] {
            verifyFixtureRoute(in: app, mode: mode)
        }
        app.buttons["Import map data"].tap()
        app.buttons["Installed regional bundles"].tap()
        let region = app.staticTexts["Synthetic region"].firstMatch
        XCTAssertTrue(region.waitForExistence(timeout: 5))
        app.buttons["Remove regional bundle"].tap()
        app.buttons["Remove Synthetic region"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: region)
        wait(for: [removed], timeout: 5)
    }

    func testPublishedSeattleBundleInstallsAndRoutesAfterRelaunch() throws {
        guard ProcessInfo.processInfo.environment["TINFOILKIT_TEST_PUBLISHED_REGION"] == "1" else {
            throw XCTSkip("Enable the public regional download smoke test on a dedicated simulator.")
        }
        verifyPublishedRegionalBundle(
            catalogEntry: NSPredicate(format: "identifier == %@", "regional-catalog-seattle-2026-11-21"),
            origin: (query: "325 9th Avenue", title: "325 9th Avenue"),
            destination: (query: "Swedish First Hill", title: "Swedish First Hill Medical Center")
        )
    }

    func testPublishedPortlandBundleInstallsAndRoutesAfterRelaunch() throws {
        guard ProcessInfo.processInfo.environment["TINFOILKIT_TEST_PUBLISHED_PORTLAND_REGION"] == "1" else {
            throw XCTSkip("Enable the Portland public regional download smoke test on a dedicated simulator.")
        }
        verifyPublishedRegionalBundle(
            catalogEntry: NSPredicate(format: "identifier BEGINSWITH %@", "regional-catalog-portland-"),
            origin: (query: "1220 Southwest 5th Avenue", title: "Portland City Hall"),
            destination: (query: "Legacy Good Samaritan", title: "Legacy Good Samaritan Medical Center"),
            mapTitlePrefix: "Portland"
        )
    }

    private func verifyPublishedRegionalBundle(
        catalogEntry: NSPredicate,
        origin: (query: String, title: String),
        destination: (query: String, title: String),
        mapTitlePrefix: String? = nil
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off", "-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        openRegionalDownload(in: app)
        let region = app.buttons.matching(catalogEntry).firstMatch
        XCTAssertTrue(region.waitForExistence(timeout: 10))
        region.tap()
        app.buttons["Review download"].tap()
        let install = app.buttons["Download and install"]
        XCTAssertTrue(app.descendants(matching: .any)["Data source"].firstMatch.waitForExistence(timeout: 30))
        for _ in 0..<4 where !install.isHittable { app.swipeUp() }
        XCTAssertTrue(install.isHittable)
        install.tap()
        let credit = app.descendants(matching: .any)["© OpenStreetMap contributors · Protomaps"].firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 180), "Expected the downloaded basemap to finish installing.")

        app.terminate()
        app.launch()
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(credit.waitForExistence(timeout: 15))
        if let mapTitlePrefix {
            let mapTitle = app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", mapTitlePrefix)
            ).firstMatch
            XCTAssertTrue(mapTitle.waitForExistence(timeout: 5))
        }
        for mode in ["Walking", "Driving"] {
            app.buttons["Directions"].tap()
            selectPublishedPlace(in: app, endpoint: "origin", query: origin.query, title: origin.title)
            selectPublishedPlace(in: app, endpoint: "destination", query: destination.query, title: destination.title)
            let travelMode = app.segmentedControls.buttons[mode]
            XCTAssertTrue(travelMode.waitForExistence(timeout: 5))
            travelMode.tap()
            app.buttons["Find offline route"].tap()
            let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(mode) · ")).firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 20))
            app.buttons["Route steps"].tap()
            XCTAssertTrue(app.navigationBars["Route steps"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.cells.firstMatch.exists)
            app.buttons["Done"].tap()
        }
    }

    private func selectPublishedPlace(in app: XCUIApplication, endpoint: String, query: String, title: String) {
        let field = app.buttons["route-endpoint-\(endpoint)"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(query)
        let result = app.staticTexts[title].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        result.tap()
    }

    private func verifyFixtureRoute(in app: XCUIApplication, mode: String) {
        let directions = app.buttons["Directions"]
        XCTAssertTrue(directions.waitForExistence(timeout: 8))
        directions.tap()
        let origin = app.buttons["route-endpoint-origin"]
        XCTAssertTrue(origin.waitForExistence(timeout: 5))
        origin.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("24 West Bypass")
        let address = app.staticTexts["24 West Bypass"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()

        let destination = app.buttons["route-endpoint-destination"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
        let services = app.buttons["Nearby services"]
        XCTAssertTrue(services.waitForExistence(timeout: 5))
        services.tap()
        let pharmacyCategory = app.buttons["Pharmacy"]
        XCTAssertTrue(pharmacyCategory.waitForExistence(timeout: 5))
        pharmacyCategory.tap()
        let pharmacy = app.staticTexts["Fixture Pharmacy"].firstMatch
        XCTAssertTrue(pharmacy.waitForExistence(timeout: 8))
        pharmacy.tap()

        let travelMode = app.segmentedControls.buttons[mode]
        XCTAssertTrue(travelMode.waitForExistence(timeout: 5))
        travelMode.tap()
        let find = app.buttons["Find offline route"]
        XCTAssertTrue(find.isEnabled)
        find.tap()
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(mode) · ")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15), "Expected a route from the installed regional graph.")
        app.buttons["Route steps"].tap()
        XCTAssertTrue(app.navigationBars["Route steps"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.cells.firstMatch.exists)
        app.buttons["Done"].tap()
    }

    private func openRegionalDownload(in app: XCUIApplication) {
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let mapMenu = app.buttons["Import map data"]
        let entryPoint = app.buttons["Download regional bundle"]
        if !entryPoint.exists, mapMenu.waitForExistence(timeout: 10) { mapMenu.tap() }
        XCTAssertTrue(entryPoint.waitForExistence(timeout: 8))
        entryPoint.tap()
        XCTAssertTrue(app.navigationBars["Download regional bundle"].waitForExistence(timeout: 5))
    }

    func testRestoresAndInstallsPendingRegionalDownload() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let mapMenu = app.buttons["Import map data"]
        XCTAssertTrue(mapMenu.waitForExistence(timeout: 10))
        mapMenu.tap()
        app.buttons["Download regional bundle"].tap()
        let resume = app.buttons["Resume download"]
        guard resume.waitForExistence(timeout: 6) else {
            if app.textFields["HTTPS manifest URL"].exists {
                throw XCTSkip("Seed a completed synthetic pending regional download before running this test.")
            }
            XCTFail("Expected the saved download to be available for resuming.")
            return
        }
        let network = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value == %@", "Wi-Fi only", "Wi-Fi only")
        ).firstMatch
        XCTAssertTrue(network.exists)
        resume.tap()
        let credit = app.descendants(matching: .any)["Tinfoil Kit synthetic basemap fixture"].firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 15))
        mapMenu.tap()
        app.buttons["Installed regional bundles"].tap()
        let region = app.staticTexts["Synthetic region"]
        XCTAssertTrue(region.waitForExistence(timeout: 5))
        app.buttons["Remove regional bundle"].tap()
        app.buttons["Remove Synthetic region"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: region)
        wait(for: [removed], timeout: 5)
    }

    private func verifyRegionalBundleFromFiles(
        folderName: String, region: String, attribution: String? = nil,
        export: (destination: String, edition: String)? = nil
    ) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-mapDownloadPolicy", "off"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyLocation = springboard.alerts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Don' AND label ENDSWITH 'Allow'")
        ).firstMatch
        if denyLocation.waitForExistence(timeout: 3) { denyLocation.tap() }
        let mapMenu = app.buttons["Import map data"]
        XCTAssertTrue(mapMenu.waitForExistence(timeout: 10))
        mapMenu.tap()
        app.buttons["Import regional bundle"].tap()
        try pickRegionalFolder(folderName, marker: "manifest", requiresFixture: export != nil, in: app)
        let installFinished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: mapMenu)
        wait(for: [installFinished], timeout: 15)
        let error = app.alerts["Map error"]
        if error.exists {
            XCTFail(error.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " · "))
            return
        }
        if let attribution {
            XCTAssertTrue(app.staticTexts[region].waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)[attribution].firstMatch.exists)
        }

        mapMenu.tap()
        app.buttons["Installed regional bundles"].tap()
        XCTAssertTrue(app.navigationBars["Installed regional bundles"].waitForExistence(timeout: 5))
        let installed = app.staticTexts[region]
        XCTAssertTrue(installed.waitForExistence(timeout: 5))
        if let export {
            let button = app.buttons["export-regional-bundle-\(region)"]
            for _ in 0..<5 where !button.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(button.isHittable)
            button.tap()
            try pickRegionalFolder(export.destination, marker: "keep", requiresFixture: true, in: app)
            let result = app.alerts["Bundle saved to Files"]
            XCTAssertTrue(result.waitForExistence(timeout: 30), app.debugDescription)
            XCTAssertTrue(result.staticTexts.allElementsBoundByIndex.contains { $0.label.contains(export.edition) })
            result.buttons["OK"].tap()
        }
        removeRegionalBundle(region, in: app)
        if let attribution {
            app.buttons["Done"].tap()
            XCTAssertFalse(app.descendants(matching: .any)[attribution].firstMatch.exists)
        }
    }

    private func removeRegionalBundle(_ region: String, in app: XCUIApplication) {
        let remove = app.buttons["remove-regional-bundle-\(region)"]
        for _ in 0..<5 where !remove.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(remove.isHittable)
        remove.tap()
        app.buttons["Remove \(region)"].tap()
        XCTAssertTrue(app.staticTexts[region].waitForNonExistence(timeout: 8))
    }

    private func pickRegionalFolder(
        _ name: String, marker: String, requiresFixture: Bool = false, in app: XCUIApplication
    ) throws {
        let remotePicker = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let picker = app.buttons["Open"].waitForExistence(timeout: 6) ? app : remotePicker
        let destination = filesPickerFolder(name, in: picker)
        if !destination.exists {
            let back = picker.buttons["Tinfoil Kit"].firstMatch
            if back.waitForExistence(timeout: 3) { back.tap() }
        }
        if !destination.waitForExistence(timeout: 3) {
            let browse = picker.tabBars.buttons["Browse"].firstMatch
            if browse.exists { browse.tap() }
            let appFolder = filesPickerFolder("Tinfoil Kit", in: picker)
            if !appFolder.exists {
                let local = filesPickerFolder("On My iPhone", in: picker)
                if local.waitForExistence(timeout: 3) { local.tap() }
            }
            if appFolder.waitForExistence(timeout: 4) { appFolder.tap() }
        }
        guard destination.waitForExistence(timeout: 5) else {
            if requiresFixture { XCTFail(app.debugDescription + "\n" + remotePicker.debugDescription) }
            throw XCTSkip("Stage the fixture folder \(name) in Documents.")
        }
        destination.tap()
        let contents = picker.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", marker)).firstMatch
        if !contents.waitForExistence(timeout: 3), destination.exists { destination.doubleTap() }
        XCTAssertTrue(contents.waitForExistence(timeout: 6), "Open the fixture folder before confirming the selection.")
        let open = picker.buttons["Open"].firstMatch
        XCTAssertTrue(open.isEnabled)
        open.tap()
    }

    private func filesPickerFolder(_ name: String, in picker: XCUIApplication) -> XCUIElement {
        // Files groups the folder title and item count in grid view.
        let label = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")
        return picker.descendants(matching: .any).matching(label).firstMatch
    }

    func testImportsAndFindsArticleAfterRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-askUsesOnDeviceModel", "NO"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10))

        let fixture = app.staticTexts.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Climate change by Wikipedia", "Climate Test")
        ).firstMatch
        if !fixture.exists {
            if app.buttons["Import from Files"].exists {
                app.buttons["Import from Files"].tap()
            } else {
                app.buttons["Import archive"].tap()
            }
            let remotePicker = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
            let picker = app.buttons["Cancel"].waitForExistence(timeout: 3) ? app : remotePicker
            let file = picker.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Climate Test'")).firstMatch
            if !file.waitForExistence(timeout: 3) {
                let browse = picker.tabBars.buttons["Browse"].firstMatch
                if browse.exists, !browse.isSelected {
                    browse.tap()
                } else if !browse.exists, picker.buttons["Browse"].firstMatch.exists {
                    picker.buttons["Browse"].firstMatch.tap()
                }
                let folder = picker.staticTexts["Tinfoil Kit"].firstMatch
                if !folder.exists {
                    let local = picker.staticTexts["On My iPhone"].firstMatch
                    if local.waitForExistence(timeout: 4) { local.tap() }
                }
                if folder.waitForExistence(timeout: 4) { folder.tap() }
            }
            XCTAssertTrue(file.waitForExistence(timeout: 10), "The simulator Documents folder needs Climate Test.zim")
            let tile = picker.cells.containing(NSPredicate(format: "label BEGINSWITH 'Climate Test'")).firstMatch
            if tile.exists {
                tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            } else {
                file.tap()
            }
            let confirm = picker.buttons["Open"].firstMatch
            if confirm.exists, confirm.isEnabled { confirm.tap() }
            XCTAssertTrue(fixture.waitForExistence(timeout: 20), app.debugDescription)
        }

        app.terminate()
        app.launch()
        XCTAssertTrue(fixture.waitForExistence(timeout: 10))
        fixture.press(forDuration: 1)
        let verify = app.buttons["Verify checksum"]
        XCTAssertTrue(verify.waitForExistence(timeout: 5))
        verify.tap()
        let verified = app.alerts["Checksum verified"]
        XCTAssertTrue(verified.waitForExistence(timeout: 10))
        XCTAssertTrue(verified.staticTexts.containing(NSPredicate(format: "label CONTAINS 'embedded ZIM checksum'")).firstMatch.exists)
        verified.buttons["OK"].tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("anthropogenic")
        let excerpt = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'anthropogenic'")).firstMatch
        XCTAssertTrue(excerpt.waitForExistence(timeout: 70))
        excerpt.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        let findOnPage = app.buttons["Find on page"]
        XCTAssertTrue(findOnPage.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: findOnPage)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(app.buttons["Back in archive"].isEnabled)
        XCTAssertFalse(app.buttons["Forward in archive"].isEnabled)

        let removeBookmark = app.buttons["Remove bookmark"]
        if removeBookmark.exists { removeBookmark.tap() }
        let addBookmark = app.buttons["Add bookmark"]
        XCTAssertTrue(addBookmark.waitForExistence(timeout: 5))
        addBookmark.tap()
        XCTAssertTrue(removeBookmark.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        let readingList = app.buttons["Reading list"]
        XCTAssertTrue(readingList.waitForExistence(timeout: 10))
        readingList.tap()
        let saved = app.descendants(matching: .any)["reading-bookmark-entry"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(removeBookmark.waitForExistence(timeout: 10))

        app.tabBars.buttons["Ask"].tap()
        let question = app.descendants(matching: .any)["ask-question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        question.tap()
        question.typeText("What is anthropogenic climate change?")
        let done = app.buttons["ask-dismiss-keyboard"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.tabBars.buttons["Library"].isHittable)
        app.buttons["ask-submit"].tap()
        XCTAssertTrue(app.staticTexts["Quotes from saved sources"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["Answer"].exists)
        let citation = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ask-quote-")).firstMatch
        for _ in 0..<3 where !citation.isHittable { app.swipeUp() }
        XCTAssertTrue(citation.isHittable)
        citation.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        let online = app.buttons["Ask online"]
        for _ in 0..<3 where !online.isHittable { app.swipeUp() }
        XCTAssertTrue(online.isHittable)
        online.tap()
        XCTAssertTrue(app.buttons["Search Google"].waitForExistence(timeout: 5))
        for provider in ["ChatGPT", "Claude", "Google Gemini"] {
            XCTAssertTrue(app.buttons["Copy question and open \(provider)"].exists)
        }
        app.buttons["Save a web source"].tap()
        XCTAssertTrue(app.navigationBars["Saved web sources"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Source URL"].exists)
    }
}
