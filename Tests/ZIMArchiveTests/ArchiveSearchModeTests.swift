import CryptoKit
import SQLite3
import XCTest
@testable import ZIMArchive

final class ArchiveSearchModeTests: XCTestCase {
    func testCompleteWikipediaDefaultsToTitlesAndKeepsAnExistingFullTextIndex() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try climateFixture()
        let file = directory.appendingPathComponent("archive.zim")
        try FileManager.default.copyItem(at: fixture, to: file)
        let index = ArticleIndex(archiveURL: file)
        let fullWikipedia = try ["wikipedia-en-all-maxi", "wikipedia-en-all-nopic"].map {
            try publisherArchive(id: $0, from: fixture)
        }
        let unrelatedPack = try publisherArchive(id: "wikipedia-en-top", from: fixture)

        for edition in fullWikipedia {
            XCTAssertEqual(index.searchMode(for: edition), .titlesOnly)
        }
        XCTAssertEqual(index.searchMode(for: unrelatedPack), .fullText)
        XCTAssertEqual(index.storedBytes, 0)

        let previous = directory.appendingPathComponent("articles-v2.sqlite")
        try writeLegacyIndex(to: previous)
        for edition in fullWikipedia {
            XCTAssertEqual(index.searchMode(for: edition), .fullText)
        }
        XCTAssertGreaterThan(index.storedBytes, 0)
        XCTAssertEqual(try index.search("legacy").first?.path, "Climate_change")
    }

    @MainActor
    func testTitleModeStopsTextIndexingAndAllowsRebuildingAfterRelaunch() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = InstalledLibrary(directory: directory)
        let archive = try await library.importArchive(from: climateFixture())
        let file = await library.fileURL(for: archive.id)
        let index = ArticleIndex(archiveURL: file)
        let unrelated = file.deletingLastPathComponent().appendingPathComponent("articles-notes.sqlite")
        let unrelatedBytes = Data("Retained independently of the text index".utf8)
        try unrelatedBytes.write(to: unrelated)

        let indexing = LibraryIndexing(library: library)
        await indexing.refresh()
        let deadline = ContinuousClock.now + .seconds(20)
        while (indexing.progress?.fraction ?? 0) == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(indexing.progress?.id, archive.id)
        XCTAssertGreaterThan(indexing.progress?.fraction ?? 0, 0, "Wait for a committed partial index before changing mode.")
        XCTAssertFalse(index.isReady)
        XCTAssertGreaterThan(index.storedBytes, 0)

        try await indexing.setSearchMode(.titlesOnly, for: archive.id)
        await indexing.waitForProcessing()
        XCTAssertEqual(indexing.searchModes[archive.id], .titlesOnly)
        XCTAssertEqual(index.storedBytes, 0)
        XCTAssertFalse(index.hasSearchableIndex)
        XCTAssertTrue(try index.search("climate", includeIncomplete: true).isEmpty)
        XCTAssertFalse(indexing.searchable.contains(archive.id))
        XCTAssertFalse(indexing.hasPendingIndexes)
        XCTAssertNil(indexing.errors[archive.id])
        XCTAssertEqual(try Data(contentsOf: unrelated), unrelatedBytes)

        let reopenedLibrary = InstalledLibrary(directory: directory)
        let reopened = LibraryIndexing(library: reopenedLibrary)
        await reopened.refresh()
        XCTAssertEqual(reopened.archives, [archive])
        XCTAssertEqual(reopened.searchModes[archive.id], .titlesOnly)
        XCTAssertFalse(reopened.hasPendingIndexes)
        let titles = try ZIMArchive(fileURL: file).articleTitles(matching: "climate change")
        let match = try XCTUnwrap(titles.first { $0.title == "Climate change" })
        XCTAssertTrue(try ZIMArchive(fileURL: file).resource(at: match.path).mimeType.hasPrefix("text/html"))

        try await reopened.setSearchMode(.fullText, for: archive.id)
        await reopened.waitForProcessing()
        XCTAssertEqual(reopened.searchModes[archive.id], .fullText)
        XCTAssertTrue(index.isReady)
        XCTAssertTrue(reopened.searchable.contains(archive.id))
        XCTAssertGreaterThan(reopened.indexStorageBytes[archive.id] ?? 0, 0)
        XCTAssertFalse(try index.search("anthropogenic").filter {
            !$0.title.localizedCaseInsensitiveContains("anthropogenic")
                && $0.excerpt.localizedCaseInsensitiveContains("anthropogenic")
        }.isEmpty)
    }

    @MainActor
    func testAReplacementKeepsTheOriginalTitlesOnlyPreference() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try climateFixture()
        let oldPack = try publisherPack(id: "fixture", from: source)
        let newPack = PublishedPack(id: oldPack.id, title: oldPack.title, version: "2026-09", source: oldPack.source,
                                    sha256: oldPack.sha256, sizeEstimate: oldPack.sizeEstimate, attribution: oldPack.attribution)
        let library = InstalledLibrary(directory: directory)
        let original = try await library.installPack(oldPack, from: source)
        let originalURL = await library.fileURL(for: original.id)
        try ArticleIndex(archiveURL: originalURL).setSearchMode(.titlesOnly)
        let replacement = try await library.installPack(newPack, from: source, replacing: original.id)
        let replacementURL = await library.fileURL(for: replacement.id)
        let index = ArticleIndex(archiveURL: replacementURL)
        XCTAssertEqual(index.searchMode(for: replacement), .titlesOnly)

        let reopened = InstalledLibrary(directory: directory)
        let indexing = LibraryIndexing(library: reopened)
        await indexing.refresh()
        await indexing.waitForProcessing()
        XCTAssertEqual(indexing.archives, [replacement])
        XCTAssertEqual(indexing.searchModes[replacement.id], .titlesOnly)
        XCTAssertFalse(indexing.hasPendingIndexes)
        XCTAssertFalse(index.hasSearchableIndex)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalURL.path))
        XCTAssertFalse(try ZIMArchive(fileURL: replacementURL).articleTitles(matching: "climate change").isEmpty)
    }

    private func climateFixture() throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
    }

    private func temporaryDirectory() throws -> URL {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func publisherArchive(id: String, from fixture: URL) throws -> InstalledArchive {
        let pack = try publisherPack(id: id, from: fixture)
        return InstalledArchive(id: UUID(), title: pack.title, byteCount: pack.sizeEstimate, pack: pack)
    }

    private func publisherPack(id: String, from fixture: URL) throws -> PublishedPack {
        let data = try Data(contentsOf: fixture)
        let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return PublishedPack(id: id, title: "Fixture", version: "2026-06", source: fixture,
                             sha256: checksum, sizeEstimate: Int64(data.count), attribution: "Fixture")
    }

    private func writeLegacyIndex(to file: URL) throws {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        XCTAssertEqual(sqlite3_open(file.path, &connection), SQLITE_OK)
        let db = try XCTUnwrap(connection)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE VIRTUAL TABLE articles USING fts5(path UNINDEXED, title, body, label UNINDEXED);
            INSERT INTO articles VALUES ('Climate_change', 'Climate change', 'legacy full text', '');
            """, nil, nil, nil), SQLITE_OK)
    }
}
