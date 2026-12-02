import XCTest
@testable import TinfoilKit

final class RouteNarrationLanguageTests: XCTestCase {
    func testSystemChoosesTheFirstSupportedLanguageAndKeepsRegionalDetail() {
        let system = RouteNarrationLanguage.automatic
        XCTAssertEqual(system.resolvedCode(preferredLanguages: ["pt-BR", "en-US"]), "pt-BR")
        XCTAssertEqual(system.resolvedCode(preferredLanguages: ["es-MX", "en-US"]), "es-ES")
        XCTAssertEqual(system.resolvedCode(preferredLanguages: ["zh-Hant-TW", "ja-JP", "en-US"]), "ja-JP")
        XCTAssertEqual(system.resolvedCode(preferredLanguages: ["zh-Hans-CN"]), "en-US")
        XCTAssertEqual(system.resolvedCode(preferredLanguages: []), "en-US")
    }

    func testExplicitChoiceOverridesSystemAndUnknownValuesAreRejected() throws {
        let french = try XCTUnwrap(RouteNarrationLanguage(rawValue: "fr-FR"))
        XCTAssertEqual(french.resolvedCode(preferredLanguages: ["en-US"]), "fr-FR")
        XCTAssertNil(RouteNarrationLanguage(rawValue: "unknown"))
        XCTAssertFalse(RouteNarrationLanguage.supported.contains(.automatic))
    }
}
