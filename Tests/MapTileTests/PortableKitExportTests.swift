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

        let destinationLibrary = InstalledLibrary(directory: root.appendingPathComponent("Received Library", isDirectory: true))
        let imported = try await destinationLibrary.importPublishedPack(pack, from: file)
        XCTAssertEqual(imported.pack, pack)
        let importedFile = await destinationLibrary.fileURL(for: imported.id)
        let zim = try ZIMArchive(fileURL: importedFile)
        XCTAssertGreaterThan(zim.entryCount, 0)
    }

    func testCancellationAndTamperedArchiveLeaveNoKit() async throws {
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

        let task = Task {
            try await exporter.export(options, to: destination) { fraction in
                if fraction > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected export cancellation")
        } catch is CancellationError {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        }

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
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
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
                        .appendingPathComponent(filename)) else { return }
                defer { try? file.close() }
                guard let first = (try? file.read(upToCount: 1))?.first else { return }
                try? file.seek(toOffset: 0)
                try? file.write(contentsOf: Data([first ^ 1]))
            }
            XCTFail("Expected the destination checksum to fail.")
        } catch let failure as ExportReadback.ChecksumMismatch {
            XCTAssertEqual(failure.filename, filename)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        let retry = try await exporter.export(options, to: destination) { _ in }
        XCTAssertEqual(try Data(contentsOf: retry.appendingPathComponent(filename)), try Data(contentsOf: source))
    }

    func testCancellationDuringDestinationVerificationLeavesNoKit() async throws {
        let pack = try starter()
        _ = try bundledStarter(pack)
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = InstalledLibrary(directory: root.appendingPathComponent("Library", isDirectory: true))
        let regions = RegionalBundleStorage(directory: root.appendingPathComponent("Maps", isDirectory: true))
        let exporter = PortableKitExport(library: library, regions: regions)
        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let options = try await exporter.available()
        let task = Task {
            try await exporter.export(options, to: destination) { fraction in
                if fraction > 0.5 && fraction < 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation during destination verification.")
        } catch is CancellationError {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        }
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
        let result = try await exporter.export(options, to: destination) { _ in }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: result.path)),
                       Set([pack.source.lastPathComponent, "portland-2026-11-21"]))
        let scan = try PortableLibraryFolder.scan(result, catalog: [pack])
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
