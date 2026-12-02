import XCTest
@testable import ZIMArchive
import CryptoKit

private final class Fractions: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    var values: [Double] { lock.withLock { stored } }

    func append(_ value: Double) {
        lock.withLock { stored.append(value) }
    }
}

final class ZIMArchiveTests: XCTestCase {
    func testEmbeddedArticleTitlesAreSearchableBeforeIndexing() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let archive = try ZIMArchive(fileURL: fixture)
        let matches = try archive.articleTitles(matching: "climate   change")
        let article = try XCTUnwrap(matches.first { $0.title == "Climate change" })

        XCTAssertTrue(try archive.resource(at: article.path).mimeType.hasPrefix("text/html"))
        XCTAssertLessThanOrEqual(matches.count, 30)
        XCTAssertEqual(Set(matches.map(\.path)).count, matches.count)
        XCTAssertTrue(try archive.articleTitles(matching: "zz-no-such-article-title").isEmpty)
    }

    func testImportedArchiveVerificationDetectsCorruption() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let imported = try await library.importArchive(from: fixture)
        try await library.verifyArchive(imported)

        let installed = await library.fileURL(for: imported.id)
        var bytes = try Data(contentsOf: installed)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: installed, options: .atomic)
        XCTAssertGreaterThan(try ZIMArchive(fileURL: installed).entryCount, 0)
        try await library.verifyArchive(imported, checksums: false)

        do {
            try await library.verifyArchive(imported)
            XCTFail("Expected verification to reject a damaged checksum")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The ZIM archive does not match its embedded checksum.")
        }
        try Data(bytes.dropLast()).write(to: installed, options: .atomic)
        do {
            try await library.verifyArchive(imported, checksums: false)
            XCTFail("A size check must reject a truncated archive")
        } catch {
            XCTAssertEqual(error.localizedDescription, "The archive size has changed since installation.")
        }
    }

    func testVerificationInventoryLeavesStagingIntactAndReportsDamagedArchive() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = InstalledLibrary(directory: directory)
        let missing = try await library.verificationInventory()
        XCTAssertTrue(missing.archives.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let damagedID = UUID()
        let staging = directory.appendingPathComponent(".\(UUID().uuidString).partial", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent(damagedID.uuidString), withIntermediateDirectories: true
        )
        let inventory = try await library.verificationInventory()
        XCTAssertEqual(inventory.damaged, [damagedID])
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.path))
    }

    func testDamagedManifestDoesNotHideOtherArchives() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let healthy = try await library.importArchive(from: fixture)
        let broken = try await library.importArchive(from: fixture)
        let brokenFolder = await library.fileURL(for: broken.id).deletingLastPathComponent()
        try Data("not json".utf8).write(to: brokenFolder.appendingPathComponent("manifest.json"))

        let inventory = try await InstalledLibrary(directory: directory).inventory()
        XCTAssertEqual(inventory.archives, [healthy])
        XCTAssertEqual(inventory.damaged, [broken.id])

        try await library.removeArchive(broken.id)
        let repaired = try await library.inventory()
        XCTAssertEqual(repaired.archives, [healthy])
        XCTAssertTrue(repaired.damaged.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: brokenFolder.path))
    }

    func testInterruptedImportIsRemovedOnNextLaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let leftover = directory.appendingPathComponent(".\(UUID().uuidString).partial")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try Data(count: 1024).write(to: leftover.appendingPathComponent("archive.zim"))
        let unrelated = directory.appendingPathComponent(".notes.partial")
        try Data().write(to: unrelated)

        let inventory = try await InstalledLibrary(directory: directory).inventory()
        XCTAssertTrue(inventory.archives.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testImportReportsProgressAndCanBeCancelled() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let reported = Fractions()
        try await library.importArchive(from: fixture) { reported.append($0) }
        XCTAssertEqual(reported.values.last, 1)
        XCTAssertEqual(reported.values, reported.values.sorted())

        let cancelled = Task { try await library.importArchive(from: fixture) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("A cancelled import was installed")
        } catch is CancellationError {}
        let inventory = try await library.inventory()
        XCTAssertEqual(inventory.archives.count, 1)
        let hidden = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix(".") }
        XCTAssertTrue(hidden.isEmpty)
    }

    func testPackInstallCanMoveTheVerifiedDownload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let download = directory.appendingPathComponent("download.zim")
        try FileManager.default.copyItem(at: fixture, to: download)
        let pack = PublishedPack(
            id: "climate", title: "Climate test pack", version: "2024-06", source: fixture,
            sha256: "448327659c3981918da00f12f8427996f6bbc4efb4d5c14ba39704122483f0f4",
            sizeEstimate: 8_896_329, attribution: "Wikipedia contributors"
        )
        let library = InstalledLibrary(directory: directory.appendingPathComponent("Library"))
        let installed = try await library.installPack(pack, from: download, movingSource: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: download.path))
        let file = await library.fileURL(for: installed.id)
        XCTAssertEqual(try ZIMArchive(fileURL: file).mainArticle().path, "index")
    }


    func testPackUpdateKeepsOldEditionUntilReplacementIndexIsReadyAfterRelaunch() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let payload = try Data(contentsOf: fixture)
        let checksum = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let oldPack = PublishedPack(id: "update-fixture", title: "Fixture", version: "2026-06", source: fixture,
                                    sha256: checksum, sizeEstimate: Int64(payload.count), attribution: "Fixture")
        let newPack = PublishedPack(id: oldPack.id, title: oldPack.title, version: "2026-09", source: fixture,
                                    sha256: checksum, sizeEstimate: oldPack.sizeEstimate, attribution: oldPack.attribution)
        let libraryDirectory = directory.appendingPathComponent("Library")
        let library = InstalledLibrary(directory: libraryDirectory)
        let old = try await library.installPack(oldPack, from: fixture)
        let corrupt = directory.appendingPathComponent("corrupt.zim")
        try (payload + Data([1])).write(to: corrupt)

        do {
            try await library.installPack(newPack, from: corrupt, replacing: old.id)
            XCTFail("Expected the invalid download to fail verification")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
        }
        let afterFailure = try await library.archives()
        XCTAssertEqual(afterFailure, [old])

        do {
            try await library.installPack(newPack, from: fixture, replacing: old.id, expectedByteCount: Int64(payload.count) + 1)
            XCTFail("Expected mismatched publisher byte count to fail verification")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("exact byte count"))
        }
        let replacement = try await library.installPack(
            newPack, from: fixture, replacing: old.id, expectedByteCount: Int64(payload.count)
        )
        let reopened = InstalledLibrary(directory: libraryDirectory)
        let reopenedArchives = try await reopened.archives()
        XCTAssertEqual(Set(reopenedArchives.map(\.id)), [old.id, replacement.id])
        let pending = try XCTUnwrap(reopenedArchives.first { $0.replacesArchiveID == old.id })
        let earlyRemoval = try await reopened.finishUpdate(pending)
        XCTAssertNil(earlyRemoval)
        try await reopened.verifyArchive(old)

        let newURL = await reopened.fileURL(for: replacement.id)
        let index = ArticleIndex(archiveURL: newURL)
        try index.build(archiveURL: newURL) { _ in }
        let removed = try await reopened.finishUpdate(pending)
        XCTAssertEqual(removed, old.id)
        let remaining = try await reopened.archives()
        XCTAssertEqual(remaining, [replacement])
        XCTAssertFalse(try index.search("climate").isEmpty)
    }

    func testPackRepairRejectsBadDownloadsAndKeepsArchiveIdentity() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let payload = try Data(contentsOf: fixture)
        let checksum = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let pack = PublishedPack(id: "repair-fixture", title: "Fixture", version: "1", source: fixture,
                                 sha256: checksum, sizeEstimate: Int64(payload.count), attribution: "Fixture")
        let library = InstalledLibrary(directory: directory.appendingPathComponent("Library"))
        let archive = try await library.installPack(pack, from: fixture)
        let installedURL = await library.fileURL(for: archive.id)
        let candidate = directory.appendingPathComponent("bad.zim")
        try (payload + Data([0])).write(to: candidate)

        do {
            try await library.repairPack(pack, archiveID: archive.id, from: candidate)
            XCTFail("Expected bad checksum to reject the replacement")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
        }
        XCTAssertEqual(try Data(contentsOf: installedURL), payload)

        try (payload + Data([0])).write(to: installedURL)
        let downloaded = directory.appendingPathComponent("downloaded.zim")
        try FileManager.default.copyItem(at: fixture, to: downloaded)
        do {
            try await library.repairPack(
                pack, archiveID: archive.id, from: downloaded, expectedByteCount: Int64(payload.count) + 1
            )
            XCTFail("Expected repair to reject the wrong publisher size")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("exact byte count"))
        }
        XCTAssertEqual(try Data(contentsOf: installedURL), payload + Data([0]))
        try await library.repairPack(
            pack, archiveID: archive.id, from: downloaded, movingSource: true, expectedByteCount: Int64(payload.count)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded.path))
        try await library.verifyArchive(archive)
        let entries = try await library.archives()
        XCTAssertEqual(entries, [archive])
    }

    @MainActor
    func testIndexingWaitsForProcessingPermission() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "pdf-collection", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let archive = try await library.importArchive(from: fixture)
        let indexing = LibraryIndexing(library: library)
        indexing.setProcessingAllowed(false)
        await indexing.refresh()
        await indexing.waitForProcessing()
        XCTAssertTrue(indexing.hasPendingIndexes)
        XCTAssertFalse(indexing.searchable.contains(archive.id))

        indexing.setProcessingAllowed(true)
        await indexing.waitForProcessing()
        XCTAssertFalse(indexing.hasPendingIndexes)
        XCTAssertTrue(indexing.searchable.contains(archive.id))
        XCTAssertTrue(indexing.errors.isEmpty)
    }

    @MainActor
    func testSearchFindsCommittedBatchesBeforeIndexIsReady() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let archive = try await library.importArchive(from: fixture)
        let archiveURL = await library.fileURL(for: archive.id)
        let index = ArticleIndex(archiveURL: archiveURL)
        let builder = Task.detached {
            try index.build(archiveURL: archiveURL) { fraction in
                if fraction >= 0.12 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            try await builder.value
            XCTFail("Expected indexing to stop after committed batches")
        } catch is CancellationError {}
        XCTAssertFalse(index.isReady)
        XCTAssertTrue(try index.search("climate").isEmpty)
        XCTAssertFalse(try index.search("climate", includeIncomplete: true).isEmpty)

        let indexing = LibraryIndexing(library: library)
        await indexing.refresh()
        let partialRevision = indexing.searchRevision
        XCTAssertEqual(indexing.searchable, [archive.id])
        await indexing.waitForProcessing()
        XCTAssertFalse(indexing.hasPendingIndexes)
        XCTAssertTrue(index.isReady)
        XCTAssertEqual(indexing.searchable, [archive.id])
        XCTAssertGreaterThan(indexing.searchRevision, partialRevision)
        XCTAssertFalse(try index.search("climate").isEmpty)
    }

    @MainActor
    func testPackVerificationAndRemovalWhileIndexing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let payload = try Data(contentsOf: fixture)
        let checksum = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let pack = PublishedPack(id: "fixture", title: "Fixture", version: "1", source: fixture,
                                 sha256: checksum, sizeEstimate: Int64(payload.count), attribution: "Fixture")
        let library = InstalledLibrary(directory: directory)
        let installed = try await library.installPack(pack, from: fixture)
        try await library.verifyArchive(installed)
        let indexing = LibraryIndexing(library: library)
        await indexing.refresh()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while indexing.progress == nil, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(indexing.progress?.id, installed.id)
        try await indexing.removeArchive(installed.id)
        let archives = try await library.archives()
        let archiveFile = await library.fileURL(for: installed.id)
        XCTAssertTrue(archives.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archiveFile.deletingLastPathComponent().path))
        XCTAssertFalse(indexing.searchable.contains(installed.id))
        XCTAssertNil(indexing.errors[installed.id])
    }

    @MainActor
    func testIndexingSurvivesTheSubmittingTaskBeingCancelled() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let installed = try await library.importArchive(from: fixture)
        let indexing = LibraryIndexing(library: library)
        let tabTask = Task {
            await indexing.refresh()
            try await Task.sleep(for: .seconds(60))
        }
        defer { tabTask.cancel() }

        let clock = ContinuousClock()
        let startDeadline = clock.now + .seconds(10)
        while indexing.progress == nil, clock.now < startDeadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertEqual(indexing.progress?.id, installed.id)
        tabTask.cancel()

        let file = await library.fileURL(for: installed.id)
        let index = ArticleIndex(archiveURL: file)
        let finishDeadline = clock.now + .seconds(90)
        while !index.isReady, clock.now < finishDeadline, indexing.errors.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(index.isReady)
        XCTAssertTrue(indexing.searchable.contains(installed.id))
        XCTAssertFalse(try index.search("anthropogenic").isEmpty)
    }

    func testReadsArticleFromLocalWikipediaArchive() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let archive = try ZIMArchive(fileURL: file)

        let article = try archive.mainArticle()
        XCTAssertEqual(article.path, "index")
        XCTAssertEqual(article.mimeType, "text/html")
        XCTAssertTrue(String(decoding: article.data, as: UTF8.self).localizedCaseInsensitiveContains("climate change"))
        XCTAssertEqual(try archive.resource(at: article.path).data, article.data)
        XCTAssertThrowsError(try archive.resource(at: "missing-entry-for-test"))
    }

    func testReportsInvalidArchive() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("Invalid archive".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        XCTAssertThrowsError(try ZIMArchive(fileURL: file))
    }

    func testInstalledArchiveSurvivesReopeningLibrary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let installed = try await library.importArchive(from: file)

        let reopened = InstalledLibrary(directory: directory)
        let archives = try await reopened.archives()
        XCTAssertEqual(archives, [installed])
        XCTAssertGreaterThan(installed.byteCount, 0)
        let copy = await reopened.fileURL(for: installed.id)
        XCTAssertNotEqual(copy, file)
        XCTAssertEqual(try ZIMArchive(fileURL: copy).mainArticle().path, "index")
    }

    func testFailedImportDoesNotAppearInLibrary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("invalid.zim")
        try Data("Invalid archive".utf8).write(to: file)
        let storage = directory.appendingPathComponent("Library")
        let library = InstalledLibrary(directory: storage)

        do {
            try await library.importArchive(from: file)
            XCTFail("An invalid archive was accepted")
        } catch {}
        let archives = try await library.archives()
        XCTAssertTrue(archives.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: storage.path).isEmpty)
    }

    func testIndexContinuesAfterOversizedHTML() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("oversized.zim")
        try writeArchiveWithOversizedArticle(to: file)

        let archive = try ZIMArchive(fileURL: file)
        XCTAssertThrowsError(try archive.article(at: 0))
        let sample = try XCTUnwrap(archive.article(at: 0, maximumBytes: 512 * 1024))
        XCTAssertEqual(sample.data.count, 512 * 1024)
        XCTAssertTrue(String(decoding: sample.data.prefix(100), as: UTF8.self).contains("water storage"))

        let index = ArticleIndex(archiveURL: file)
        try index.build(archiveURL: file)
        XCTAssertTrue(index.isReady)
        XCTAssertEqual(try index.search("cistern").map(\.path), ["small"])
    }

    private func writeArchiveWithOversizedArticle(to file: URL) throws {
        func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }

        let oversizedSize = UInt32(65 * 1024 * 1024)
        let oversizedStart = Data("<html><body>water storage</body></html>".utf8)
        let smallArticle = Data("<html><body>inspect the cistern</body></html>".utf8)
        let mime = Data("text/html\0\0".utf8)
        let urlTable = 80 + mime.count
        let clusterTable = urlTable + 2 * 8
        let firstEntry = clusterTable + 8

        var entries = Data()
        var entryOffsets: [Int] = []
        for (blob, name) in ["oversized", "small"].enumerated() {
            entryOffsets.append(firstEntry + entries.count)
            append(UInt16(0), to: &entries) // HTML MIME index
            entries.append(contentsOf: [0, 0x43]) // no parameters, namespace C
            append(UInt32(0), to: &entries) // revision
            append(UInt32(0), to: &entries) // cluster index
            append(UInt32(blob), to: &entries)
            entries.append(contentsOf: "\(name)\0\(name) article\0".utf8)
        }
        let cluster = firstEntry + entries.count

        var bytes = Data()
        append(UInt32(0x044D495A), to: &bytes)
        append(UInt16(6), to: &bytes)
        append(UInt16(1), to: &bytes)
        bytes.append(Data(count: 16)) // UUID
        append(UInt32(2), to: &bytes)
        append(UInt32(1), to: &bytes)
        for offset in [UInt64(urlTable), .max, UInt64(clusterTable), 80] { append(offset, to: &bytes) }
        append(UInt32(0), to: &bytes) // main page
        append(UInt32.max, to: &bytes) // layout page
        append(UInt64(0), to: &bytes) // no checksum
        bytes.append(mime)
        for offset in entryOffsets + [cluster] { append(UInt64(offset), to: &bytes) }
        bytes.append(entries)
        bytes.append(1) // uncompressed cluster
        let firstBlob = UInt32(3 * 4)
        let smallBlob = firstBlob + oversizedSize
        for offset in [firstBlob, smallBlob, smallBlob + UInt32(smallArticle.count)] { append(offset, to: &bytes) }
        bytes.append(oversizedStart)
        bytes.append(Data(repeating: 0x20, count: 512 * 1024 - oversizedStart.count))
        try bytes.write(to: file)

        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        try output.seek(toOffset: UInt64(cluster + 1) + UInt64(smallBlob))
        try output.write(contentsOf: smallArticle)
    }

    func testFullTextSearchResumesForAnArchiveAboveOneGiB() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let file = directory.appendingPathComponent("large.zim")
        try makeSparseArchive(from: fixture, at: file)
        XCTAssertGreaterThan(try XCTUnwrap(file.resourceValues(forKeys: [.fileSizeKey]).fileSize), 1 << 30)
        let index = ArticleIndex(archiveURL: file)
        let interrupted = Task.detached {
            var checkpoint = 0.0
            do {
                try index.build(archiveURL: file) { progress in
                    if progress > 0 {
                        checkpoint = progress
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }
                XCTFail("Indexing should have been interrupted after its first committed batch")
            } catch is CancellationError {}
            return checkpoint
        }
        let checkpoint = try await interrupted.value
        XCTAssertGreaterThan(checkpoint, 0)
        XCTAssertLessThan(checkpoint, 1)
        XCTAssertFalse(index.isReady)

        var firstProgress: Double?
        try ArticleIndex(archiveURL: file).build(archiveURL: file) { progress in
            if firstProgress == nil { firstProgress = progress }
        }
        XCTAssertEqual(firstProgress, checkpoint)

        let reopenedIndex = ArticleIndex(archiveURL: file)
        let matches = try reopenedIndex.search("anthropogenic")
        let match = try XCTUnwrap(matches.first {
            !$0.title.localizedCaseInsensitiveContains("anthropogenic")
                && $0.excerpt.localizedCaseInsensitiveContains("anthropogenic")
        })
        let article = try ZIMArchive(fileURL: file).resource(at: match.path)
        XCTAssertTrue(String(decoding: article.data, as: UTF8.self).localizedCaseInsensitiveContains("anthropogenic"))
    }

    private func makeSparseArchive(from fixture: URL, at file: URL) throws {
        // Move the trailing ZIM checksum past a sparse gap to exercise a large file without a large download.
        var bytes = try Data(contentsOf: fixture)
        bytes.removeLast(16)
        let checksumPosition = 1 << 30
        var position = UInt64(checksumPosition).littleEndian
        withUnsafeBytes(of: &position) { bytes.replaceSubrange(72..<80, with: $0) }
        try bytes.write(to: file)

        var checksum = Insecure.MD5()
        checksum.update(data: bytes)
        let zeros = Data(count: 1024 * 1024)
        var remaining = checksumPosition - bytes.count
        while remaining >= zeros.count {
            checksum.update(data: zeros)
            remaining -= zeros.count
        }
        checksum.update(data: zeros.prefix(remaining))
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(checksumPosition))
        try handle.write(contentsOf: Data(checksum.finalize()))
    }

    func testPublishedFilesImportRejectsWrongSizeAndSameSizeWrongBytes() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let payload = try Data(contentsOf: fixture)
        let pack = publisherFixture(fixture, byteCount: Int64(payload.count))
        let libraryDirectory = root.appendingPathComponent("Library")
        let library = InstalledLibrary(directory: libraryDirectory)
        let selected = root.appendingPathComponent("selected.zim")

        for bytes in [Data(payload.dropLast()), payload + Data([0])] {
            try bytes.write(to: selected)
            do {
                try await library.importPublishedPack(pack, from: selected)
                XCTFail("Expected exact-byte verification to reject the selection")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("byte count"))
            }
        }

        var wrongBytes = payload
        wrongBytes[wrongBytes.count - 1] ^= 1
        try wrongBytes.write(to: selected)
        do {
            try await library.importPublishedPack(pack, from: selected)
            XCTFail("Expected checksum verification to reject same-size wrong bytes")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
        }
        let afterFailure = try await library.archives()
        XCTAssertTrue(afterFailure.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: libraryDirectory.path).isEmpty)

        try payload.write(to: selected)
        let reported = Fractions()
        let imported = try await library.importPublishedPack(pack, from: selected) { reported.append($0) }
        XCTAssertEqual(imported.pack, pack)
        XCTAssertEqual(imported.byteCount, Int64(payload.count))
        XCTAssertEqual(reported.values.last, 1)
        XCTAssertEqual(try Data(contentsOf: selected), payload)
        try await library.verifyArchive(imported)
    }

    func testPublishedFilesImportRejectsFileThatGrowsDuringCopy() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let selected = root.appendingPathComponent("selected.zim")
        try FileManager.default.copyItem(at: fixture, to: selected)
        let byteCount = Int64(try XCTUnwrap(selected.resourceValues(forKeys: [.fileSizeKey]).fileSize))
        let pack = publisherFixture(fixture, byteCount: byteCount)
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library"))

        do {
            try await library.importPublishedPack(pack, from: selected) { fraction in
                guard fraction == 0, let writer = try? FileHandle(forWritingTo: selected) else { return }
                defer { try? writer.close() }
                _ = try? writer.seekToEnd()
                try? writer.write(contentsOf: Data([0]))
            }
            XCTFail("Expected copy to reject growth beyond the confirmed size")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("byte count"))
        }
        let installed = try await library.archives()
        XCTAssertTrue(installed.isEmpty)
        let attributes = try FileManager.default.attributesOfItem(atPath: selected.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.int64Value, byteCount + 1)
    }

    func testPublishedFilesImportReusesVerifiedContentAcrossEditionMetadata() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let data = try Data(contentsOf: fixture)
        let library = InstalledLibrary(directory: directory)
        // Curated installs historically use estimates. Only the Files publisher import requires exact length.
        let curated = publisherFixture(fixture, id: "curated-climate", byteCount: 1)
        let approved = publisherFixture(fixture, byteCount: Int64(data.count))
        let existing = try await library.installPack(curated, from: fixture)
        let reused = try await library.importPublishedPack(approved, from: fixture)
        XCTAssertEqual(reused, existing)
        let beforeDamage = try await library.archives()
        XCTAssertEqual(beforeDamage, [existing])

        let installedFile = await library.fileURL(for: existing.id)
        var changed = data
        changed[changed.count - 1] ^= 1
        try changed.write(to: installedFile, options: .atomic)
        let imported = try await library.importPublishedPack(approved, from: fixture)
        XCTAssertNotEqual(imported.id, existing.id)
        XCTAssertEqual(imported.pack, approved)
        XCTAssertEqual(try Data(contentsOf: installedFile), changed)
        try await library.verifyArchive(imported)
    }

    func testDownloadedPublisherFileVerifiesBeforeMovingAndReusesInstalledBytes() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let data = try Data(contentsOf: fixture)
        let pack = publisherFixture(fixture, byteCount: Int64(data.count))
        let file = root.appendingPathComponent("download.zim")
        let directory = root.appendingPathComponent("Library")
        let library = InstalledLibrary(directory: directory)
        var wrongBytes = data
        wrongBytes[wrongBytes.count - 1] ^= 1
        for (bytes, reason) in [(Data(data.dropLast()), "byte count"), (wrongBytes, "checksum")] {
            try bytes.write(to: file)
            do {
                try await library.installDownloadedPublishedPack(pack, from: file)
                XCTFail("Expected verification to reject the staged download")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(reason))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
        let failedInventory = try await library.archives()
        XCTAssertTrue(failedInventory.isEmpty)
        try data.write(to: file)
        let installed = try await library.installDownloadedPublishedPack(pack, from: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        try data.write(to: file)
        let reopened = InstalledLibrary(directory: directory)
        let differentMetadata = publisherFixture(fixture, id: "other-record", byteCount: Int64(data.count))
        let reused = try await reopened.installDownloadedPublishedPack(differentMetadata, from: file)
        XCTAssertEqual(reused, installed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try await reopened.verifyArchive(installed)
    }

    func testInstalledPublisherPackKeepsTitlesAndResumesFullTextSearch() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let staged = root.appendingPathComponent("staged.zim")
        try FileManager.default.copyItem(at: fixture, to: staged)
        let size = try XCTUnwrap(staged.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let pack = publisherFixture(fixture, byteCount: Int64(size))
        let directory = root.appendingPathComponent("Library")
        let library = InstalledLibrary(directory: directory)
        let installed = try await library.installDownloadedPublishedPack(pack, from: staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        let archiveURL = await library.fileURL(for: installed.id)
        let archive = try ZIMArchive(fileURL: archiveURL)
        let title = try XCTUnwrap(archive.articleTitles(matching: "climate change").first { $0.title == "Climate change" })
        XCTAssertTrue(try archive.resource(at: title.path).mimeType.hasPrefix("text/html"))

        let index = ArticleIndex(archiveURL: archiveURL)
        let progress = Fractions()
        let interrupted = Task.detached {
            try index.build(archiveURL: archiveURL) { fraction in
                progress.append(fraction)
                if fraction > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            try await interrupted.value
            XCTFail("Expected indexing to stop after committing a batch")
        } catch is CancellationError {}
        XCTAssertTrue(index.hasSearchableIndex)
        XCTAssertFalse(index.isReady)

        let reopened = InstalledLibrary(directory: directory)
        let inventory = try await reopened.archives()
        XCTAssertEqual(inventory, [installed])
        let resumed = ArticleIndex(archiveURL: archiveURL)
        var resumedAt: Double?
        try resumed.build(archiveURL: archiveURL) { if resumedAt == nil { resumedAt = $0 } }
        let savedFraction = try XCTUnwrap(progress.values.last)
        XCTAssertGreaterThan(savedFraction, 0)
        XCTAssertEqual(resumedAt, savedFraction)
        XCTAssertTrue(resumed.isReady)
        let matches = try resumed.search("anthropogenic climate change")
        let match = try XCTUnwrap(matches.first { !$0.excerpt.isEmpty })
        XCTAssertTrue(try archive.resource(at: match.path).mimeType.hasPrefix("text/html"))
    }

    private func publisherFixture(_ source: URL, id: String = "publisher-climate", byteCount: Int64) -> PublishedPack {
        PublishedPack(id: id, title: "Climate test pack", version: "2024-06", source: source,
                      sha256: "448327659c3981918da00f12f8427996f6bbc4efb4d5c14ba39704122483f0f4",
                      sizeEstimate: byteCount, attribution: "Wikipedia contributors")
    }

    func testPublisherVerificationPreservesInstalledEdition() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "climate", withExtension: "zim"))
        let library = InstalledLibrary(directory: directory)
        let edition = PublishedPack(
            id: "climate", title: "Climate test pack", version: "2024-06", source: fixture,
            sha256: "448327659c3981918da00f12f8427996f6bbc4efb4d5c14ba39704122483f0f4",
            sizeEstimate: 8_896_329, attribution: "Wikipedia contributors"
        )
        let installed = try await library.installPack(edition, from: fixture)
        let duplicate = try await library.installPack(edition, from: fixture)
        XCTAssertEqual(duplicate, installed)

        let badUpdate = PublishedPack(
            id: edition.id, title: edition.title, version: "2024-07", source: fixture,
            sha256: String(repeating: "0", count: 64), sizeEstimate: edition.sizeEstimate, attribution: edition.attribution
        )
        do {
            try await library.installPack(badUpdate, from: fixture, replacing: installed.id)
            XCTFail("An archive with a bad checksum was accepted")
        } catch {
            XCTAssertTrue(error is InstalledLibrary.PublisherChecksumMismatch)
        }
        let archives = try await library.archives()
        XCTAssertEqual(archives, [installed])
        let installedURL = await library.fileURL(for: installed.id)
        XCTAssertEqual(try ZIMArchive(fileURL: installedURL).mainArticle().path, "index")
    }
}
