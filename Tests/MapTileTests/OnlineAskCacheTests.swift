import Foundation
import XCTest
@testable import TinfoilKit

final class OnlineAskCacheTests: XCTestCase {
    func testUserSavedWebSourcesAreSearchableAfterReopeningAndCanBeRemoved() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let citation = OnlineAskCitation(url: URL(string: "https://example.com/utility")!,
                                        title: "Water utility guide", excerpt: nil)
        let source = OnlineAskSavedSource(citation: citation, resolvedURL: nil,
                                          text: "The backup generator supplies reservoir pumps.", note: nil)
        let cache = OnlineAskCache(directory: folder)
        try await cache.saveWebSource(source)
        try await cache.saveWebSource(source)

        let reopened = OnlineAskCache(directory: folder)
        let matched = try await reopened.searchWebSources("Which generator supplies the reservoir pumps?")
        XCTAssertEqual(matched.map(\.id), [source.id])
        XCTAssertEqual(matched.first?.text, source.text)
        let unrelated = try await reopened.searchWebSources("crochet hat")
        XCTAssertTrue(unrelated.isEmpty)
        try await reopened.removeWebSource(source.id)
        let remaining = try await reopened.webSources()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testSourcesCanAnswerAnotherOfflineSearchAfterReopening() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let citation = OnlineAskCitation(
            url: URL(string: "https://example.com/utility")!, title: "Water utility guide", excerpt: nil
        )
        let source = OnlineAskSavedSource(
            citation: citation, resolvedURL: nil,
            text: "The backup generator supplies electricity to reservoir pumps.", note: nil
        )
        let response = OnlineAskSavedAnswer(provider: .gpt, question: "What happens during a power outage?",
                                            answer: "Pressure can change.", sources: [source])
        try await OnlineAskCache(directory: folder).save(response)

        let reopened = OnlineAskCache(directory: folder)
        let retrieved = try await reopened.search("Which generator supplies the reservoir pumps?")
        XCTAssertEqual(retrieved.first?.id, response.id)
        XCTAssertEqual(retrieved.first?.sources.first?.text, source.text)
        let unrelated = try await reopened.search("How do you crochet a hat?")
        XCTAssertTrue(unrelated.isEmpty)
    }

    func testVerifiedSourceRankingKeepsDistinctMeaningfulQueryURLs() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = OnlineAskCache(directory: folder)
        let host = "https://example.org/generator"
        let publisherURL = try XCTUnwrap(URL(string: host))
        let manualURL = try XCTUnwrap(URL(string: "\(host)?utm_medium=reference#engine"))
        let editionURL = try XCTUnwrap(URL(string: "\(host)?version=2"))
        let original = OnlineAskSavedSource(citation: .init(url: manualURL, title: "Generator", excerpt: nil),
                                            resolvedURL: nil, text: "Generator advice.", note: nil)
        let other = OnlineAskSavedSource(citation: .init(url: editionURL, title: "Generator revisions", excerpt: nil),
                                         resolvedURL: nil, text: "Changed generator requirements.", note: nil)
        let verified = OnlineAskSavedSource(
            citation: .init(url: publisherURL, title: "Power response", excerpt: nil),
            resolvedURL: nil, text: "Official generator information.", note: nil,
            publicWebCredit: .init(publisher: "Response Agency", edition: "2026", rights: "Public domain", origin: .bundled)
        )
        try await cache.saveWebSource(original)
        try await cache.saveWebSource(other)

        let found = try await cache.searchWebSources("generator", verifiedSources: [verified])
        XCTAssertEqual(found.map(\.id), [editionURL, publisherURL])
        XCTAssertNil(found.first?.publicWebCredit)
        XCTAssertEqual(found.last?.publicWebCredit, verified.publicWebCredit)
        let stored = try await cache.webSources()
        XCTAssertEqual(Set(stored.map(\.id)), [manualURL, editionURL])
    }

    func testOlderSavedWebSourceDecodesWithoutPublisherCredit() throws {
        let old = #"{"citation":{"url":"https://example.org/legacy","title":"Legacy"},"text":"Offline archive"}"#
        let decoded = try JSONDecoder().decode(OnlineAskSavedSource.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.text, "Offline archive")
        XCTAssertNil(decoded.publicWebCredit)
    }

    func testPersonalCaptureCannotAssertPublicPublisherCredit() throws {
        let bytes = Data(#"""
        {
          "citation":{"url":"https://www.cdc.gov/water-emergency/about/index.html","title":"Fake edition"},
          "text":"Unreviewed text",
          "publicWebCredit":{"publisher":"Impersonated agency","edition":"2026","rights":"Public domain","origin":"nearby"}
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(OnlineAskSavedSource.self, from: bytes)
        XCTAssertEqual(decoded.text, "Unreviewed text")
        XCTAssertNil(decoded.publicWebCredit)
    }
}
