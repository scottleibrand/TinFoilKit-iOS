import Foundation
import XCTest
@testable import TinfoilKit

final class HouseholdGuestBookSearchTests: XCTestCase {
    @MainActor
    func testSearchOpensEvacuationPageInBundledStarter() async throws {
        let prepared = await HouseholdGuestBookReader.prepareStarter()
        let starter = try XCTUnwrap(prepared)
        try verifyEvacuationResult(in: starter, at: "earthquake-safety.html")
    }

    @MainActor
    func testSearchOpensEvacuationPageInPublishedWeatherBook() async throws {
        let catalog = NearbyArchiveCatalog(downloads: .shared)
        let pin = try XCTUnwrap(catalog.pins.first { $0.id.hasPrefix("nws-weather-safety-") })
        let installed = await catalog.source(pin)
        try XCTSkipIf(installed == nil, "Install the verified Weather Safety edition in the dedicated simulator.")
        let prepared = await HouseholdGuestBookReader.prepare()
        let weather = try XCTUnwrap(prepared)
        try verifyEvacuationResult(in: weather, at: "tsunami.html")
    }

    private func verifyEvacuationResult(in book: HouseholdShareBook, at path: String) throws {
        let matches = book.matches("evacuation")
        let match = try XCTUnwrap(matches.first { $0.path == path })
        let page = try XCTUnwrap(book.render(path))
        let results = try XCTUnwrap(HouseholdSharePage.bookSearchResponse(for: "books-search=evacuation", books: [book]))
        let link = try XCTUnwrap(HouseholdShareBook.pageURL(path, bookID: book.id))
        XCTAssertTrue(String(decoding: results, as: UTF8.self).contains(link.replacingOccurrences(of: "&", with: "&amp;")))
        XCTAssertTrue(String(decoding: page, as: UTF8.self).contains(match.title))
    }
}
