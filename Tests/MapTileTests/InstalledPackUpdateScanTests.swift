import Foundation
import XCTest
import ZIMArchive
@testable import TinfoilKit

final class InstalledPackUpdateScanTests: XCTestCase {
    func testTargetsKeepTheNewestInstalledEditionAndAnExactCatalogMirror() throws {
        let older = archive(id: "wiki", title: "Wikipedia", stem: "wikipedia_en_all_nopic", edition: "2026-01")
        let newer = archive(id: "wiki", title: "Wikipedia", stem: "wikipedia_en_all_nopic", edition: "2026-06",
                            replaces: older.id)
        let variant = archive(id: "wiki-maxi", title: "Wikipedia", stem: "wikipedia_en_all_maxi", edition: "2026-02")
        let untrusted = archive(id: "untrusted", title: "Untrusted", stem: "untrusted", edition: "2026-03",
                                host: "download.kiwix.org.example.org")
        let imported = InstalledArchive(id: UUID(), title: "Imported", byteCount: 100, pack: nil)
        let mirrorPack = try XCTUnwrap(PackCatalog.entries.first {
            $0.pack.id == "wikipedia-en-simple-mini" && $0.isDefault
        }?.pack)
        XCTAssertFalse(KiwixCatalog.isTrustedArchiveURL(mirrorPack.source))
        let mirror = InstalledArchive(id: UUID(), title: mirrorPack.title, byteCount: mirrorPack.sizeEstimate, pack: mirrorPack)

        let targets = InstalledPackUpdateScan.targets(from: [newer, untrusted, variant, older, imported, mirror])
        XCTAssertEqual(Set(targets.map(\.id)), ["wiki", "wiki-maxi", mirrorPack.id])
        XCTAssertEqual(targets.count, 3)
        XCTAssertEqual(targets.first { $0.id == "wiki" }?.pack, newer.pack)
        XCTAssertEqual(targets.first { $0.id == "wiki-maxi" }?.series.filenamePrefix, "wikipedia_en_all_maxi_")
        XCTAssertEqual(targets.first { $0.id == mirrorPack.id }?.pack, mirrorPack)
    }

    func testCheckSelectsNewestTrustedEditionOfTheExactVariant() async throws {
        let installed = archive(id: "wiki", title: "Wikipedia", stem: "wikipedia_en_all_nopic", edition: "2026-06")
        let target = try XCTUnwrap(InstalledPackUpdateScan.targets(from: [installed]).first)
        let expected = book("wikipedia_en_all_nopic_2026-10")
        let result = try await InstalledPackUpdateScan.check(target) { series in
            XCTAssertEqual(series.baseline, "2026-06")
            return [
                self.book("wikipedia_en_all_maxi_2026-12"),
                self.book("wikipedia_es_all_nopic_2026-12"),
                self.book("wikipedia_en_all_nopic_2026-12", host: "untrusted.example.org"),
                self.book("wikipedia_en_all_nopic_2026-07"),
                self.book("wikipedia_en_all_nopic_2026-05"),
                expected
            ]
        }
        XCTAssertEqual(result.id, target.id)
        XCTAssertEqual(result.book?.id, expected.id)
        XCTAssertNil(result.error)
    }

    func testCheckDistinguishesNoUpdateFromAnErrorAndPropagatesCancellation() async throws {
        let installed = archive(id: "wiki", title: "Wikipedia", stem: "wikipedia_en_all_nopic", edition: "2026-06")
        let target = try XCTUnwrap(InstalledPackUpdateScan.targets(from: [installed]).first)
        let noUpdate = try await InstalledPackUpdateScan.check(target) { _ in
            [self.book("wikipedia_en_all_nopic_2026-06")]
        }
        let failure = try await InstalledPackUpdateScan.check(target) { _ in throw URLError(.cannotConnectToHost) }
        XCTAssertNil(noUpdate.book)
        XCTAssertNil(noUpdate.error)
        XCTAssertNil(failure.book)
        XCTAssertNotNil(failure.error)

        do {
            _ = try await InstalledPackUpdateScan.check(target) { _ in throw CancellationError() }
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        }
    }

    private func archive(
        id: String, title: String, stem: String, edition: String, host: String = "download.kiwix.org",
        replaces: UUID? = nil
    ) -> InstalledArchive {
        let source = URL(string: "https://\(host)/zim/wikipedia/\(stem)_\(edition).zim")!
        let pack = PublishedPack(id: id, title: title, version: edition, source: source,
                                 sha256: String(repeating: "1", count: 64), sizeEstimate: 100, attribution: "Fixture")
        return InstalledArchive(id: UUID(), title: title, byteCount: 100, pack: pack, replacesArchiveID: replaces)
    }

    private func book(_ filename: String, host: String = "download.kiwix.org") -> KiwixCatalog.Book {
        .init(id: UUID(), title: filename, summary: "", language: "eng", updated: "", creator: "", estimatedBytes: 100,
              metalinkURL: URL(string: "https://\(host)/zim/wikipedia/\(filename).zim.meta4")!, readerURL: nil)
    }
}
