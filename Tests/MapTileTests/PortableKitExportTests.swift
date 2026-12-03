import Foundation
import XCTest
@testable import TinfoilKit
import ZIMArchive

final class PortableKitExportTests: XCTestCase {
    func testPortableStarterRoundTripAndDestinationCollision() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Source Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Source Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let occupied = destination.appendingPathComponent("Tinfoil Kit Offline Kit", isDirectory: true)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: false)
        let marker = occupied.appendingPathComponent("keep.txt")
        try Data("Keep this copy".utf8).write(to: marker)

        let options = try await exporter.available()
        XCTAssertEqual(options.packs.compactMap(\.pack), [pack])
        XCTAssertTrue(options.regions.isEmpty)
        let result = try await exporter.export(options, to: destination) { _ in }
        XCTAssertEqual(result.lastPathComponent, "Tinfoil Kit Offline Kit 2")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "Keep this copy")
        let file = result.appendingPathComponent(pack.source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: source))

        let card = try String(contentsOf: result.appendingPathComponent("START-HERE.html"), encoding: .utf8)
        let inventory = try String(contentsOf: result.appendingPathComponent("INVENTORY.txt"), encoding: .utf8)
        let terms = try XCTUnwrap(PackCatalog.entries.first { $0.pack == pack }?.termsURL)
        XCTAssertTrue(card.contains(pack.title))
        XCTAssertTrue(card.contains("Install offline kit from Files"))
        XCTAssertFalse(card.contains(root.path))
        for detail in [pack.title, pack.version, pack.source.lastPathComponent, String(pack.sizeEstimate),
                       pack.attribution, terms.absoluteString, "Install offline kit from Files"] {
            XCTAssertTrue(inventory.contains(detail), "Inventory should include \(detail)")
        }
        XCTAssertFalse(inventory.contains(root.path))
        XCTAssertFalse(inventory.contains("Portland area"))

        let scan = try PortableLibraryFolder.scan(result, catalog: [pack])
        XCTAssertEqual(scan.packs.map(\.pack), [pack])
        XCTAssertTrue(scan.regions.isEmpty)
        let match = try XCTUnwrap(scan.packs.first)
        let destinationLibrary = InstalledLibrary(directory: root.appendingPathComponent("Received Library", isDirectory: true))
        let imported = try await destinationLibrary.importPublishedPack(match.pack, from: match.file)
        XCTAssertEqual(imported.pack, pack)
        let importedFile = await destinationLibrary.fileURL(for: imported.id)
        let zim = try ZIMArchive(fileURL: importedFile)
        XCTAssertGreaterThan(zim.entryCount, 0)
    }

    func testTamperedSourceLeavesNoPublishedKit() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let installed = try await library.importPublishedPack(pack, from: source)
        let options = try await exporter.available()
        XCTAssertEqual(options.packs, [installed])

        let installedFile = await library.fileURL(for: installed.id)
        let output = try FileHandle(forUpdating: installedFile)
        let first = try XCTUnwrap(output.read(upToCount: 1)?.first)
        try output.seek(toOffset: 0)
        try output.write(contentsOf: Data([first ^ 1]))
        try output.close()
        do {
            _ = try await exporter.export(options, to: destination) { _ in }
            XCTFail("Expected checksum failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
            let content = try checkpointContent(in: destination)
            XCTAssertFalse(FileManager.default.fileExists(atPath: content.appendingPathComponent(pack.source.lastPathComponent).path))
        }
    }

    func testDamagedDestinationFailsReadbackBeforePublication() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let options = try await exporter.available()
        let filename = pack.source.lastPathComponent
        do {
            _ = try await exporter.export(options, to: destination) { fraction in
                guard fraction == 0.5,
                      let names = try? FileManager.default.contentsOfDirectory(atPath: destination.path),
                      let stage = names.first(where: { $0.hasPrefix(".tinfoilkit-portable-") }),
                      let file = try? FileHandle(forUpdating: destination.appendingPathComponent(stage)
                        .appendingPathComponent("content").appendingPathComponent(filename)) else { return }
                defer { try? file.close() }
                guard let first = (try? file.read(upToCount: 1))?.first else { return }
                try? file.seek(toOffset: 0)
                try? file.write(contentsOf: Data([first ^ 1]))
            }
            XCTFail("Expected the destination checksum to fail.")
        } catch let failure as ExportReadback.ChecksumMismatch {
            XCTAssertEqual(failure.filename, filename)
        }
        let content = try checkpointContent(in: destination)
        XCTAssertFalse(FileManager.default.fileExists(atPath: content.appendingPathComponent(filename).path))
        let retry = try await PortableKitExport(library: library, regions: regions)
            .export(options, to: destination) { _ in }
        XCTAssertEqual(try Data(contentsOf: retry.appendingPathComponent(filename)), try Data(contentsOf: source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [retry.lastPathComponent])
    }

    func testCancellationDuringVerificationResumesWithoutRewritingTheCompletedPack() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let options = try await exporter.available()
        try await pauseAfterCopying(exporter, options: options, destination: destination)
        let filename = pack.source.lastPathComponent
        let staged = try checkpointContent(in: destination).appendingPathComponent(filename)
        XCTAssertEqual(try Data(contentsOf: staged), try Data(contentsOf: source))
        let date = try markStagedFile(staged)

        let result = try await PortableKitExport(library: library, regions: regions)
            .export(options, to: destination) { _ in }
        let final = result.appendingPathComponent(filename)
        XCTAssertEqual(try fileModificationDate(final), date)
        XCTAssertEqual(try Data(contentsOf: final), try Data(contentsOf: source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [result.lastPathComponent])
    }

    func testSpaceReviewLeavesFreshAndInterruptedExportsUntouched() async throws {
        let pack = try starter()
        _ = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let libraryDirectory = root.appendingPathComponent("Library", isDirectory: true)
        let library = InstalledLibrary(directory: libraryDirectory)
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let options = try await exporter.available()

        let fresh = try await exporter.review(options, at: destination)
        XCTAssertEqual(fresh.totalBytes, fresh.remainingBytes)
        XCTAssertGreaterThan(fresh.totalBytes, pack.sizeEstimate, "The inventory and setup card also need space.")
        XCTAssertEqual(fresh.reclaimableBytes, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: libraryDirectory.path))

        try await pauseAfterCopying(exporter, options: options, destination: destination)
        let content = try checkpointContent(in: destination)
        let staged = content.appendingPathComponent(pack.source.lastPathComponent)
        let date = try markStagedFile(staged)
        let completed = try await exporter.review(options, at: destination)
        XCTAssertEqual(completed.totalBytes, fresh.totalBytes)
        XCTAssertEqual(completed.remainingBytes, 0)
        XCTAssertEqual(completed.reclaimableBytes, 0)
        XCTAssertEqual(try fileModificationDate(staged), date)

        let partial = Data(repeating: 42, count: 128)
        try partial.write(to: staged)
        let interrupted = try await exporter.review(options, at: destination)
        XCTAssertEqual(interrupted.totalBytes, fresh.totalBytes)
        XCTAssertEqual(interrupted.remainingBytes, pack.sizeEstimate)
        XCTAssertTrue((0...Int64(partial.count)).contains(interrupted.reclaimableBytes))
        XCTAssertEqual(try Data(contentsOf: staged), partial, "Only a real retry may remove a partial file.")
        XCTAssertEqual(try checkpointContent(in: destination), content)
    }

    func testAddsGuidesWhenResumingAnExportStartedBeforeGuidesWereAvailable() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)

        let filename = pack.source.lastPathComponent
        let checkpoint = try PortableKitCheckpoint(destination: destination, items: [
            .init(folder: nil, filename: filename, byteCount: pack.sizeEstimate, sha256: pack.sha256)
        ])
        let staged = checkpoint.content.appendingPathComponent(filename)
        try FileManager.default.copyItem(at: source, to: staged)
        let originalDate = try markStagedFile(staged)

        let exporter = PortableKitExport(library: library, regions: regions)
        let options = try await exporter.available()
        let review = try await exporter.review(options, at: destination)
        XCTAssertEqual(review.remainingBytes, review.totalBytes - pack.sizeEstimate)
        XCTAssertGreaterThan(review.remainingBytes, 0, "The guide files are still needed.")
        let result = try await exporter.export(options, to: destination) { _ in }
        XCTAssertEqual(try fileModificationDate(result.appendingPathComponent(filename)), originalDate)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: result.path)),
                       Set([filename, "START-HERE.html", "INVENTORY.txt"]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [result.lastPathComponent])
    }

    func testCheckpointDoesNotOverwriteUnknownFilesOrFollowSymlinks() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let options = try await exporter.available()
        try await pauseAfterCopying(exporter, options: options, destination: destination)

        let content = try checkpointContent(in: destination)
        let extra = content.appendingPathComponent("unrelated.txt")
        let marker = Data("Unrelated file".utf8)
        try marker.write(to: extra)
        do {
            _ = try await exporter.review(options, at: destination)
            XCTFail("Expected review to reject unknown checkpoint contents.")
        } catch {
            XCTAssertEqual(try Data(contentsOf: extra), marker)
        }
        do {
            _ = try await exporter.export(options, to: destination) { _ in }
            XCTFail("Expected export to reject unknown checkpoint contents.")
        } catch {
            XCTAssertEqual(try Data(contentsOf: extra), marker)
            XCTAssertEqual(try checkpointContent(in: destination), content)
        }
        try FileManager.default.removeItem(at: extra)

        let expected = content.appendingPathComponent(pack.source.lastPathComponent)
        try FileManager.default.removeItem(at: expected)
        let original = root.appendingPathComponent("Unrelated archive.zim")
        try FileManager.default.copyItem(at: source, to: original)
        try FileManager.default.createSymbolicLink(at: expected, withDestinationURL: original)
        do {
            _ = try await exporter.export(options, to: destination) { _ in }
            XCTFail("Expected export to reject a checkpoint symlink.")
        } catch {
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: expected.path), original.path)
            XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: source))
            XCTAssertEqual(try checkpointContent(in: destination), content)
        }
    }

    func testRetryReplacesAnIncompleteStagedFile() async throws {
        let pack = try starter()
        let source = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let options = try await exporter.available()
        try await pauseAfterCopying(exporter, options: options, destination: destination)

        let filename = pack.source.lastPathComponent
        let staged = try checkpointContent(in: destination).appendingPathComponent(filename)
        let partial = try FileHandle(forWritingTo: staged)
        try partial.truncate(atOffset: 128)
        try partial.close()
        let final = try await PortableKitExport(library: library, regions: regions)
            .export(options, to: destination) { _ in }
        XCTAssertEqual(try Data(contentsOf: final.appendingPathComponent(filename)), try Data(contentsOf: source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [final.lastPathComponent])
    }

    func testStarterAndPortlandExportIntoOneFolder() async throws {
        let pack = try starter()
        _ = try bundledStarter(pack)
        let fixture = URL.documentsDirectory.appendingPathComponent("Portable Portland Fixture", isDirectory: true)
        guard FileManager.default.fileExists(atPath: fixture.appendingPathComponent("manifest.json").path) else {
            throw XCTSkip("Stage the published Portland bundle in Portable Portland Fixture.")
        }
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let installed = try await regions.install(fixture)
        let options = try await exporter.available()
        XCTAssertEqual(options.regions.map(\.id), [installed.id])

        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try await pauseAfterCopying(exporter, options: options, destination: destination)
        let regionalFilename = installed.manifest.assets.places.filename
        let stage = try checkpointContent(in: destination)
        let places = stage.appendingPathComponent("portland-2026-11-21").appendingPathComponent(regionalFilename)
        let date = try markStagedFile(places)
        let result = try await PortableKitExport(library: library, regions: regions)
            .export(options, to: destination) { _ in }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: result.path)),
                       Set([pack.source.lastPathComponent, "portland-2026-11-21", "START-HERE.html", "INVENTORY.txt"]))
        let card = try String(contentsOf: result.appendingPathComponent("START-HERE.html"), encoding: .utf8)
        let inventory = try String(contentsOf: result.appendingPathComponent("INVENTORY.txt"), encoding: .utf8)
        XCTAssertTrue(card.contains(installed.manifest.region))
        for detail in [installed.manifest.region, installed.manifest.dataVersion, "portland-2026-11-21",
                       installed.manifest.attribution, installed.manifest.licenseURL.absoluteString] {
            XCTAssertTrue(inventory.contains(detail), "Inventory should include \(detail)")
        }
        XCTAssertEqual(try fileModificationDate(result.appendingPathComponent("portland-2026-11-21")
            .appendingPathComponent(regionalFilename)), date)
        let scan = try PortableLibraryFolder.scan(result, catalog: [pack])
        XCTAssertEqual(scan.packs.map(\.pack), [pack])
        XCTAssertEqual(scan.regions.map(\.manifest), [installed.manifest])
        let book = try XCTUnwrap(scan.packs.first)
        let region = try XCTUnwrap(scan.regions.first)
        let destinationLibrary = InstalledLibrary(directory: root.appendingPathComponent("Received Library", isDirectory: true))
        let receivedBook = try await destinationLibrary.installPack(book.pack, from: book.file)
        XCTAssertEqual(receivedBook.pack, pack)

        let receivedMapDirectory = root.appendingPathComponent("Received Maps", isDirectory: true)
        let destinationRegions = RegionalBundleStorage(directory: receivedMapDirectory)
        let manifestFile = region.folder.appendingPathComponent("manifest.json")
        let pinned = try Data(contentsOf: manifestFile)
        try (pinned + Data("\n".utf8)).write(to: manifestFile)
        do {
            _ = try await destinationRegions.install(region.folder, matchingManifestSHA256: region.entry.source.sha256)
            XCTFail("Expected changed manifest bytes after discovery to fail the published checksum.")
        } catch RegionalBundleManifest.Error.invalidManifest {
            let unchanged = try await destinationRegions.installedBundles()
            XCTAssertTrue(unchanged.isEmpty)
        }
        try pinned.write(to: manifestFile)
        let imported = try await destinationRegions.install(region.folder, matchingManifestSHA256: region.entry.source.sha256)
        XCTAssertEqual(imported.manifest, installed.manifest)
        XCTAssertTrue(imported.isUsable)
        let indexes = try await RegionalPlaceStorage(bundleDirectory: receivedMapDirectory).installedIndexes()
        let search = RegionalPlaceSearch(regions: indexes)
        XCTAssertFalse(try search.search("Vancouver City Hall", near: nil).isEmpty)
    }

    private func pauseAfterCopying(_ exporter: PortableKitExport, options: PortableKitExport.Options,
                                   destination: URL) async throws {
        let task = Task {
            try await exporter.export(options, to: destination) { fraction in
                if fraction > 0.5 && fraction < 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation during destination verification.")
        } catch is CancellationError {
            _ = try checkpointContent(in: destination)
        }
    }

    private func checkpointContent(in destination: URL) throws -> URL {
        let names = try FileManager.default.contentsOfDirectory(atPath: destination.path)
        XCTAssertEqual(names.count, 1, "Only an unpublished checkpoint should be present.")
        let name = try XCTUnwrap(names.first { $0.hasPrefix(".tinfoilkit-portable-") })
        return destination.appendingPathComponent(name).appendingPathComponent("content")
    }

    private func markStagedFile(_ file: URL) throws -> Date {
        let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: file.path)
        return try fileModificationDate(file)
    }

    private func fileModificationDate(_ file: URL) throws -> Date {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        return try XCTUnwrap(attributes[.modificationDate] as? Date)
    }

    private func starter() throws -> PublishedPack {
        try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == "tinfoil-kit-offline-starter" }?.pack)
    }

    private func bundledStarter(_ pack: PublishedPack) throws -> URL {
        guard let source = PackCatalog.bundledCopy(for: pack) else {
            throw XCTSkip("This test uses the standard build’s bundled Offline Starter.")
        }
        return source
    }

    private func temporaryFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
