import XCTest
@testable import TinfoilKit

final class DesktopKitDiscoveryTests: XCTestCase {
    @MainActor
    func testBonjourDisplaysUntrustedNamesWithoutFormattingOrControlCharacters() {
        XCTAssertEqual(DesktopKitDiscovery.displayName("  Kitchen\u{202E}\n  computer  "), "Kitchen computer")
        XCTAssertEqual(DesktopKitDiscovery.displayName("\n\u{200B}"), "Unnamed kit")
        XCTAssertEqual(DesktopKitDiscovery.displayName(String(repeating: "a", count: 100)).count, 63)
    }

    @MainActor
    func testResolverReturnsOnlyLocalNumericHTTPSOrigins() {
        XCTAssertEqual(DesktopKitDiscovery.localOrigin(address: 0xC0A8_0102, port: 8000)?.absoluteString,
                       "https://192.168.1.2:8000")
        XCTAssertEqual(DesktopKitDiscovery.localOrigin(address: 0xA9FE_0102, port: 8000)?.absoluteString,
                       "https://169.254.1.2:8000")
        XCTAssertNil(DesktopKitDiscovery.localOrigin(address: 0x0808_0808, port: 8000))
        XCTAssertNil(DesktopKitDiscovery.localOrigin(address: 0x7F00_0001, port: 8000))
        XCTAssertNil(DesktopKitDiscovery.localOrigin(address: 0xC0A8_0102, port: 0))
    }

    func testDiscoveredOriginOverridesOnlyAddressAndRequiresPinnedInvitation() throws {
        let pin = String(repeating: "A", count: 43)
        let link = "http://192.168.1.8:8000/?code=12345678&pin=\(pin)"
        let invitation = try DesktopKitConnection.Invitation(link)
        let discovered = try XCTUnwrap(URL(string: "https://192.168.1.10:8001"))
        XCTAssertEqual(try invitation.pairingOrigin(discoveredAddress: nil).url.absoluteString,
                       "https://192.168.1.8:8000")
        let origin = try invitation.pairingOrigin(discoveredAddress: discovered)
        XCTAssertEqual(origin.url, discovered)
        XCTAssertEqual(origin.host, "192.168.1.10")
        XCTAssertEqual(invitation.pin.count, 32)
        XCTAssertThrowsError(try DesktopKitConnection.Invitation("http://192.168.1.8:8000/?code=12345678"))

        for address in [
            "https://8.8.8.8:8000", "https://127.0.0.1:8000", "https://kit.local:8000", "http://192.168.1.10:8001",
            "https://192.168.1.10", "https://192.168.1.10:8001/share",
            "https://192.168.1.10:8001?code=12345678", "https://user@192.168.1.10:8001"
        ] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertThrowsError(try invitation.pairingOrigin(discoveredAddress: url), address)
        }
    }
}
