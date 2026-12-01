import Foundation
import XCTest
@testable import TinfoilKit

final class NearbyPublicWebCatalogTests: XCTestCase {
    func testBundledPublicWebEditionsRetainVerifiedCreditAndOfflineText() throws {
        if Bundle.main.object(forInfoDictionaryKey: "TFKLightweightProfile") as? Bool == true {
            throw XCTSkip("The lightweight profile acquires the web editions from peers.")
        }
        let sources = NearbyPublicWebCatalog.availableSources()
        XCTAssertEqual(Set(sources.map(\.citation.title)), [
            "How to Make Water Safe in an Emergency", "Food Safety During Power Outages"
        ])
        for edition in NearbyPublicWebEdition.editions {
            let source = try XCTUnwrap(sources.first { $0.id == edition.source })
            XCTAssertEqual(source.publicWebCredit?.publisher, edition.publisher)
            XCTAssertEqual(source.publicWebCredit?.edition, edition.edition)
            XCTAssertEqual(source.publicWebCredit?.origin, .bundled)
            XCTAssertNil(source.citation.excerpt)
            XCTAssertTrue(try XCTUnwrap(source.text).contains(edition.source.absoluteString))
            XCTAssertTrue(try XCTUnwrap(source.text).contains("MIT License"))
        }
    }
}
