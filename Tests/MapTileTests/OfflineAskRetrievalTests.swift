import Foundation
import XCTest
import ZIMArchive
@testable import TinfoilKit

final class OfflineAskRetrievalTests: XCTestCase {
    func testPublishedSustainableLivingPackInstallsAndOpensAnOfflineCitation() async throws {
        let archiveName = "sustainability.stackexchange.com_en_all_2026-10.zim"
        let fixture = URL.documentsDirectory.appendingPathComponent(archiveName)
        guard FileManager.default.fileExists(atPath: fixture.path) else {
            throw XCTSkip("Stage the exact Sustainable Living edition in the dedicated simulator’s Documents folder.")
        }
        let pack = try XCTUnwrap(PackCatalog.entries.first {
            $0.isDefault && $0.pack.id == "sustainability-stackexchange-en"
        }?.pack)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = InstalledLibrary(directory: directory)
        let installed = try await library.importPublishedPack(pack, from: fixture)
        let file = await library.fileURL(for: installed.id)
        try ArticleIndex(archiveURL: file).build(archiveURL: file)

        let result = try await LibraryPassages.search(question: "compost", suggestedQueries: [],
                                                       archives: [installed], library: library)
        XCTAssertEqual(result.unreadableArchives, 0)
        let match = try XCTUnwrap(result.sources.first {
            $0.match.title.localizedCaseInsensitiveContains("compost") ||
                $0.match.excerpt.localizedCaseInsensitiveContains("compost")
        })
        XCTAssertEqual(match.archive.pack, pack)
        let article = try ZIMArchive(fileURL: file).resource(at: match.match.path)
        XCTAssertEqual(article.mimeType, "text/html")
        XCTAssertFalse(article.data.isEmpty)
    }

    func testFindsMatchingPDFPagesAcrossArchivesAndResolvesCitations() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "pdf-collection", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let first = try await library.importArchive(from: fixture)
        let second = try await library.importArchive(from: fixture)
        for archive in [first, second] {
            let file = await library.fileURL(for: archive.id)
            try ArticleIndex(archiveURL: file).build(archiveURL: file)
        }

        let result = try await LibraryPassages.search(
            question: "ceramic filtration protozoa", suggestedQueries: ["protozoa", "ceramic filtration"],
            archives: [first, second], library: library
        )
        XCTAssertEqual(result.unreadableArchives, 0)
        XCTAssertEqual(result.sources.count, 2)
        XCTAssertEqual(Set(result.sources.map(\.id)).count, 2)
        XCTAssertEqual(Set(result.sources.map(\.archive.id)), Set([first.id, second.id]))
        let quoteIndices = LibraryPassages.quoteIndices(for: "ceramic filtration protozoa", excerpts: result.sources.map(\.match.excerpt))
        let quote = try XCTUnwrap(quoteIndices.first)
        XCTAssertEqual(quoteIndices.count, 1)
        XCTAssertTrue(result.sources[quote].match.excerpt.localizedCaseInsensitiveContains("ceramic filtration"))
        for index in result.sources.indices {
            let source = result.sources[index]
            let page = try XCTUnwrap(ArchivePDFReference(articlePath: source.match.path))
            XCTAssertEqual(page.path, "files/Water Guide.pdf")
            XCTAssertEqual(page.pageIndex, 1)
            let link = try XCTUnwrap(URL(string: "tinfoil-source://article/\(index + 1)"))
            XCTAssertEqual(AnswerCitations.sourceIndex(from: link, sourceCount: result.sources.count), index)
        }
        XCTAssertEqual(AnswerCitations.indices(in: "Ceramic filtration is covered in both references [1] [2].",
                                              sourceCount: result.sources.count), [0, 1])
        XCTAssertTrue(AnswerCitations.indices(in: "An invalid citation [3].", sourceCount: result.sources.count).isEmpty)
    }
}
