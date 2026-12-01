import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class NearbySharedTextTests: XCTestCase {
    func testRoundTripKeepsSelectedCitationPositionsAndCleansPublisherLink() throws {
        let original = try XCTUnwrap(URL(string: "https://user:secret@EXAMPLE.org:443/reference?token=private#account"))
        let citation = NearbySharedText.Citation(number: 7, title: "Publisher", origin: "Reference",
                                                 excerpt: "Source passage", url: original)
        let local = NearbySharedText.Citation(number: 12, title: "Local reference", origin: "Archive",
                                             url: URL(fileURLWithPath: "/local/path"))
        let payload = try XCTUnwrap(NearbySharedText(kind: .ask, title: "Emergency water", answer: "Read [7] and [12].",
                                                     citations: [citation, local]))
        let bytes = try payload.encoded()
        let decoded = try NearbySharedText.decode(bytes)
        XCTAssertEqual(decoded, payload)
        XCTAssertNil(decoded.question)
        XCTAssertEqual(decoded.citations.map(\.id), [7, 12])
        XCTAssertEqual(decoded.citations.first?.url?.absoluteString, "https://example.org/reference")
        XCTAssertNil(decoded.citations.last?.url)
        let wire = String(decoding: bytes, as: UTF8.self)
        for forbidden in ["secret", "token", "account", "/local/path", "archiveID", "provider"] {
            XCTAssertFalse(wire.contains(forbidden))
        }
    }

    func testRejectsUnsupportedFieldsVersionsURLsAndBounds() throws {
        for url in ["file:///private/a", "http://localhost/a", "https://router.local/a", "https://127.1/a",
                    "https://0x7f000001/a", "https://[::1]/a", "https://example.org:8443/a", "https://host.home.arpa/a"] {
            XCTAssertNil(NearbySharedText.safePublisherURL(URL(string: url)), url)
        }
        let publisher = try XCTUnwrap(URL(string: "https://example.org/source"))
        let page = try XCTUnwrap(NearbySharedText(kind: .web, title: "Source", webText: "Article text", webURL: publisher))
        let original = try dictionary(page.encoded())
        for (key, value) in [("schemaVersion", 2), ("webURL", "https://example.org/source?secret=1"),
                             ("webURL", "https://192.168.1.1/router"), ("provider", "Private account"),
                             ("question", "An unrelated private question")] as [(String, Any)] {
            var changed = original
            changed[key] = value
            XCTAssertThrowsError(try NearbySharedText.decode(JSONSerialization.data(withJSONObject: changed)), key)
        }

        let citation = NearbySharedText.Citation(number: 7, title: "Book", origin: "Archive")
        XCTAssertNil(NearbySharedText(kind: .ask, title: "Duplicate citations", citations: [citation, citation]))
        XCTAssertNil(NearbySharedText(kind: .ask, title: "No selection"))
        XCTAssertNil(NearbySharedText(kind: .ask, title: "A\nB", question: "Question"))
        XCTAssertNil(NearbySharedText(kind: .ask, title: "Question", question: String(repeating: "é", count: 4_097)))
        XCTAssertNil(NearbySharedText(kind: .ask, title: "Question", question: "A\u{0}B"))
        let longEscaped = try XCTUnwrap(NearbySharedText(kind: .web, title: "Source",
                                                        webText: String(repeating: "\"", count: 256 * 1_024), webURL: publisher))
        XCTAssertThrowsError(try longEscaped.encoded())
        XCTAssertThrowsError(try NearbySharedText.decode(Data(repeating: 0, count: NearbySharedText.maximumBytes + 1)))

        let ask = try XCTUnwrap(NearbySharedText(kind: .ask, title: "Local quote", citations: [citation]))
        var askFields = try dictionary(ask.encoded())
        askFields["citations"] = [["number": 7, "title": "Book", "origin": "Archive", "archiveID": UUID().uuidString]]
        XCTAssertThrowsError(try NearbySharedText.decode(JSONSerialization.data(withJSONObject: askFields)))
    }

    func testInstallSearchRelaunchDedupAndRemoval() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Received", isDirectory: true)
        let stage = root.appendingPathComponent("staged.zim")
        let store = NearbySharedTextStore(directory: directory)
        let empty = try await store.items()
        XCTAssertTrue(empty.isEmpty)
        let sample = try XCTUnwrap(NearbySharedText(kind: .ask, title: "Résumé", question: "How do filters work?",
                                                   answer: "Clean filters catch particles.",
                                                   citations: [.init(number: 7, title: "Manual", origin: "Water library",
                                                                     excerpt: "Use a cyclone separator.")]))
        let bytes = try sample.encoded()
        let digest = Self.digest(bytes)
        try bytes.write(to: stage)
        try await store.install(from: stage, digest: digest, kind: .ask, expectedTitle: "Résumé")
        let firstItems = try await store.items()
        let first = try XCTUnwrap(firstItems.first)
        XCTAssertEqual(first.id, digest)
        XCTAssertEqual(first.content, sample)

        let reopened = NearbySharedTextStore(directory: directory)
        try await reopened.install(from: stage, digest: digest, kind: .ask)
        let items = try await reopened.items()
        XCTAssertEqual(items, [first])
        for term in ["RESUME", "particles", "cyclone"] {
            let results = try await reopened.search(term)
            XCTAssertEqual(results, [first])
        }
        let unrelated = try await reopened.search("pizza")
        XCTAssertTrue(unrelated.isEmpty)
        try await reopened.remove(digest)
        let afterRemoval = try await reopened.items()
        XCTAssertTrue(afterRemoval.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stage.path))
    }

    func testRejectsMismatchedOfferDigestAndSymlinkWithoutPublishing() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NearbySharedTextStore(directory: root.appendingPathComponent("Received"))
        let staged = root.appendingPathComponent("staged.zim")
        let link = root.appendingPathComponent("linked.zim")
        let sample = try XCTUnwrap(NearbySharedText(kind: .ask, title: "Answer", answer: "Read the reference."))
        let bytes = try sample.encoded()
        let digest = Self.digest(bytes)
        try bytes.write(to: staged)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: staged)
        do {
            try await store.install(from: staged, digest: String(repeating: "0", count: 64), kind: .ask)
            XCTFail("Installed text with the wrong checksum")
        } catch NearbySharedTextStore.StoreError.checksumMismatch {}
        do {
            try await store.install(from: staged, digest: digest, kind: .web)
            XCTFail("Installed text with the wrong kind")
        } catch NearbySharedTextStore.StoreError.mismatchedOffer {}
        do {
            try await store.install(from: staged, digest: digest, kind: .ask, expectedTitle: "Substituted title")
            XCTFail("Installed text with the wrong approved title")
        } catch NearbySharedTextStore.StoreError.mismatchedOffer {}
        do {
            try await store.install(from: link, digest: digest, kind: .ask)
            XCTFail("Installed text from a symbolic link")
        } catch NearbySharedTextStore.StoreError.invalidFile {}
        let items = try await store.items()
        XCTAssertTrue(items.isEmpty)
    }

    private func dictionary(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
