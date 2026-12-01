import CryptoKit
import Foundation
import XCTest
import ZIMArchive
@testable import TinfoilKit

@MainActor
final class NearbyPrivateLibraryTests: XCTestCase {
    func testManualAndLegacyImportsAreOfferedButDesktopAndPublishedCopiesAreExcluded() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "pdf-collection", withExtension: "zim"))
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library"))
        let service = NearbyPrivateLibrary(library: library, restrictedDigests: [])
        let bytes = try Data(contentsOf: fixture)
        let manual = try await seedImport(in: library, bytes: bytes, origin: .files)
        let legacy = try await seedImport(in: library, bytes: bytes, origin: nil)
        let legacyURL = await library.fileURL(for: legacy.id)
        let desktop = root.appendingPathComponent("desktop.zim")
        try bytes.write(to: desktop)
        try await library.importDownloadedArchive(from: desktop)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let pack = PublishedPack(id: "fixture", title: "Published fixture", version: "1",
                                 source: URL(string: "https://example.invalid/pdf.zim")!, sha256: digest,
                                 sizeEstimate: Int64(bytes.count), attribution: "Tinfoil Kit synthetic fixture")
        let published = root.appendingPathComponent("published.zim")
        try bytes.write(to: published)
        try await library.installDownloadedPublishedPack(pack, from: published)

        let shareable = try await service.shareableArchives()
        XCTAssertEqual(Set(shareable.map(\.id)), [manual.id, legacy.id])
        XCTAssertEqual(manual.importOrigin, .files)
        let prepared = try await service.prepare(legacy)
        XCTAssertEqual(prepared.file, legacyURL)
        XCTAssertEqual(prepared.byteCount, UInt64(bytes.count))
        XCTAssertEqual(prepared.digest, digest)
        let restricted = NearbyPrivateLibrary(library: library, restrictedDigests: [digest])
        do {
            _ = try await restricted.prepare(manual)
            XCTFail("A restricted edition was shared under its manual import.")
        } catch NearbyPrivateLibrary.ArchiveError.restricted {}
        try await library.removeArchive(legacy.id)
        do {
            _ = try await service.prepare(legacy)
            XCTFail("An removed archive remained available for sharing.")
        } catch NearbyPrivateLibrary.ArchiveError.unavailable {}
    }

    func testReceivedPrivateArchiveIsIndexedAndRepeatTransferDoesNotDuplicate() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "pdf-collection", withExtension: "zim"))
        let bytes = try Data(contentsOf: fixture)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Library")
        let library = InstalledLibrary(directory: directory)
        let indexing = LibraryIndexing(library: library)
        let service = NearbyPrivateLibrary(library: library, indexing: indexing, restrictedDigests: [])
        let staged = root.appendingPathComponent("checkpoint.zim")
        try bytes.write(to: staged)

        try await service.install(from: staged, title: "  Water\n\u{202E} Guide\u{0000}", digest: digest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        await indexing.waitForProcessing()
        let reopened = InstalledLibrary(directory: directory)
        let installed = try await reopened.archives()
        let received = try XCTUnwrap(installed.first)
        XCTAssertEqual(received.title, "Water Guide")
        XCTAssertEqual(received.importOrigin, .nearby)
        XCTAssertEqual(received.receivedSHA256, digest)
        XCTAssertNil(received.pack)
        XCTAssertTrue(indexing.searchable.contains(received.id))
        let archiveURL = await reopened.fileURL(for: received.id)
        XCTAssertFalse(try ArticleIndex(archiveURL: archiveURL).search("protozoa").isEmpty)
        let shareable = try await service.shareableArchives()
        XCTAssertTrue(shareable.isEmpty)

        try bytes.write(to: staged)
        let second = NearbyPrivateLibrary(library: reopened, restrictedDigests: [])
        try await second.install(from: staged, title: "Duplicate", digest: digest)
        let afterRetry = try await reopened.archives()
        XCTAssertEqual(afterRetry, [received])
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))

        var tampered = bytes
        tampered[tampered.count - 1] ^= 1
        try tampered.write(to: staged)
        do {
            try await second.install(from: staged, title: "Wrong checksum", digest: digest)
            XCTFail("An invalid checkpoint was accepted as a duplicate.")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The Nearby archive failed its checksum.")
        }
    }

    func testNearbyTitleIsBoundedAndRemovesControlCharacters() {
        XCTAssertEqual(NearbyPrivateLibrary.displayTitle("\n\t\u{202E}\u{0000}"), "Imported archive")
        XCTAssertEqual(NearbyPrivateLibrary.displayTitle(" A\n\tB \u{202E} C  "), "A B C")
        XCTAssertEqual(NearbyPrivateLibrary.displayTitle(String(repeating: "日", count: 100)).utf8.count, 159)
    }

    private func seedImport(in library: InstalledLibrary, bytes: Data,
                            origin: InstalledArchive.ImportOrigin?) async throws -> InstalledArchive {
        let archive = InstalledArchive(id: UUID(), title: "Local fixture", byteCount: Int64(bytes.count),
                                       pack: nil, importOrigin: origin)
        let file = await library.fileURL(for: archive.id)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: file)
        try JSONEncoder().encode(archive).write(to: folder.appendingPathComponent("manifest.json"))
        return archive
    }
}
