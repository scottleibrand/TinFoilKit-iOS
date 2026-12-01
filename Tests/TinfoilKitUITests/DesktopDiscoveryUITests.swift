import XCTest

final class DesktopDiscoveryUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testDiscoveredDesktopStillRequiresItsInvitationKey() throws {
        guard let name = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_DISCOVERY_NAME"],
              let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_INVITATION"] else {
            throw XCTSkip("Start the TLS desktop fixture and advertise _tinfoilkit._tcp on the local network.")
        }
        let wrongPin = try staleInvitation(invitation, replacingPin: String(repeating: "A", count: 43))
        let realPin = try staleInvitation(invitation)
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]

        selectDesktop(name, in: app)
        let connect = app.buttons["Connect and copy files"]
        let map = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Copy desktop basemap")).firstMatch
        XCTAssertFalse(connect.isEnabled)
        XCTAssertFalse(map.exists)

        submit(wrongPin, in: app)
        let failure = app.staticTexts["desktop-connection-message"]
        XCTAssertTrue(failure.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(failure.label.contains("did not match the invitation"), failure.label)
        XCTAssertFalse(map.exists)

        app.terminate()
        selectDesktop(name, in: app)
        submit(realPin, in: app)
        XCTAssertTrue(map.waitForExistence(timeout: 25), app.debugDescription)
    }

    func testDirectInvitationStillConnectsWithoutStartingDiscovery() throws {
        guard let invitation = ProcessInfo.processInfo.environment["TINFOILKIT_TEST_DESKTOP_INVITATION"] else {
            throw XCTSkip("Start the TLS desktop fixture on the local network.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-hasSeenOfflineStarterGuide", "YES"]
        app.launch()
        app.buttons["Desktop kit"].tap()
        submit(invitation.trimmingCharacters(in: .whitespacesAndNewlines), in: app)
        let map = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Copy desktop basemap")).firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.buttons["desktop-discovery-start"].exists)
    }

    private func selectDesktop(_ name: String, in app: XCUIApplication) {
        app.launch()
        let desktop = app.buttons["Desktop kit"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 10))
        desktop.tap()

        let search = app.buttons["desktop-discovery-start"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let policy = springboard.alerts.containing(NSPredicate(format: "label CONTAINS[c] %@", "local network"))
            .firstMatch
        if policy.waitForExistence(timeout: 3) {
            let allow = policy.buttons["Allow"]
            if allow.exists { allow.tap() }
        }

        let kit = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "desktop-discovery-kit", name
        )).firstMatch
        XCTAssertTrue(kit.waitForExistence(timeout: 15), app.debugDescription)
        kit.tap()
        XCTAssertTrue(app.descendants(matching: .any)["desktop-discovery-selected"].firstMatch
            .waitForExistence(timeout: 5))
    }

    private func submit(_ invitation: String, in app: XCUIApplication) {
        let entry = app.textFields["desktop-invitation"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        entry.typeText(invitation)
        let connect = app.buttons["Connect and copy files"]
        XCTAssertTrue(connect.isEnabled)
        connect.tap()
    }

    private func staleInvitation(_ raw: String, replacingPin: String? = nil) throws -> String {
        var invitation = try XCTUnwrap(URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)))
        let query = try XCTUnwrap(invitation.queryItems)
        let code = try XCTUnwrap(query.first { $0.name == "code" }?.value)
        let pin = try XCTUnwrap(query.first { $0.name == "pin" }?.value)
        invitation.host = "127.0.0.1"
        invitation.port = 1
        invitation.queryItems = [
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "pin", value: replacingPin ?? pin)
        ]
        return try XCTUnwrap(invitation.url?.absoluteString)
    }
}
