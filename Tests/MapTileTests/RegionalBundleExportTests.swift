import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class RegionalBundleExportTests: XCTestCase {
    func testPublishedEditionsWithOriginalNoticesAreEligibleForExport() throws {
        for entry in RegionalBundleCatalog.publishedEntries {
            let file = try XCTUnwrap(Bundle.main.url(forResource: entry.id, withExtension: "json",
                                                    subdirectory: "NearbyRegional"))
            let manifest = try RegionalBundleManifest.read(from: file, matchingSHA256: entry.source.sha256)
            let installed = RegionalBundleStorage.Installed(id: UUID(), manifest: manifest, isUsable: true)
            XCTAssertTrue(RegionalBundleStorage.canExport(installed), "Missing export notice for \(entry.id)")
        }
    }

    func testPublishedCorridorExportsVerifiesAndReimportsWithoutOverwriting() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("Seattle Portland Corridor Fixture", isDirectory: true)
        let originalManifest = fixture.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: originalManifest.path) else {
            throw XCTSkip("Stage the complete published corridor bundle in Seattle Portland Corridor Fixture.")
        }
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceDirectory = root.appendingPathComponent("SourceBundles", isDirectory: true)
        let storage = RegionalBundleStorage(directory: sourceDirectory)
        let installed = try await storage.install(fixture)
        XCTAssertTrue(RegionalBundleStorage.canExport(installed))

        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let progress = ExportProgress()
        let output = try await storage.export(installed, to: destination) { progress.record($0) }
        try assertChild(output, of: destination)
        let samples = progress.samples
        XCTAssertTrue(samples.allSatisfy { (0...1).contains($0) })
        XCTAssertTrue(zip(samples, samples.dropFirst()).allSatisfy { $0.0 <= $0.1 })
        XCTAssertTrue(samples.contains(0.5), "All files must be written before destination verification starts.")
        XCTAssertTrue(samples.contains { $0 > 0.5 && $0 < 1 }, "Reading the staged assets advances progress.")
        XCTAssertEqual(samples.last, 1)

        let catalog = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first { $0.id == "seattle-portland-2026-11-29" })
        let manifestPath = output.appendingPathComponent("manifest.json")
        let exportedManifest = try Data(contentsOf: manifestPath)
        XCTAssertEqual(exportedManifest, try Data(contentsOf: originalManifest))
        let digest = SHA256.hash(data: exportedManifest).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, catalog.source.sha256)
        XCTAssertEqual(try RegionalBundleManifest.read(from: manifestPath), installed.manifest)
        let notice = output.appendingPathComponent("NOTICE.md")
        let originalNotice = try XCTUnwrap(Bundle.main.url(forResource: "seattle-portland-NOTICE", withExtension: "md",
                                                          subdirectory: "NearbyRegional"))
        XCTAssertEqual(try Data(contentsOf: notice), try Data(contentsOf: originalNotice))
        XCTAssertTrue(try String(contentsOf: notice, encoding: .utf8).contains("OpenStreetMap contributors"))
        XCTAssertEqual(try children(output), Set(installed.manifest.assets.downloadFiles.map(\.filename) + ["manifest.json", "NOTICE.md"]))
        for asset in installed.manifest.assets.downloadFiles {
            let file = output.appendingPathComponent(asset.filename)
            XCTAssertEqual(RegionalDownloadState.regularSize(file), asset.byteCount)
            let hash = try RegionalDownloadState.hash(file, byteCount: asset.byteCount)
            XCTAssertEqual(RegionalDownloadState.hex(hash), asset.sha256)
        }

        let note = output.appendingPathComponent("Keep this file.txt")
        let originalNote = Data("Existing Files content".utf8)
        try originalNote.write(to: note)
        let duplicate = try await storage.export(installed, to: destination) { _ in }
        try assertChild(duplicate, of: destination)
        XCTAssertNotEqual(duplicate.standardizedFileURL, output.standardizedFileURL)
        XCTAssertEqual(try children(destination), Set([output.lastPathComponent, duplicate.lastPathComponent]))
        XCTAssertEqual(try Data(contentsOf: note), originalNote)
        XCTAssertEqual(try Data(contentsOf: manifestPath), exportedManifest)
        XCTAssertEqual(try Data(contentsOf: duplicate.appendingPathComponent("manifest.json")), exportedManifest)
        try FileManager.default.removeItem(at: duplicate)

        try await assertOfflineReadiness(output, under: root, expected: installed.manifest)

        let canceled = Task {
            try await storage.export(installed, to: destination) { fraction in
                if fraction > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await canceled.value
            XCTFail("Expected cancellation during the export.")
        } catch is CancellationError {
            XCTAssertEqual(try children(destination), Set([output.lastPathComponent]))
        }

        let sourceGraph = sourceDirectory.appendingPathComponent(installed.id.uuidString)
            .appendingPathComponent("routing/tiles.tar")
        try corruptFirstByte(of: sourceGraph)
        let afterCorruption = try await storage.installedBundles()
        XCTAssertTrue(try XCTUnwrap(afterCorruption.first).isUsable, "A same-size edit should exercise digest verification.")
        do {
            _ = try await storage.export(installed, to: destination) { _ in }
            XCTFail("Expected the modified routing graph to fail verification.")
        } catch let error as RegionalBundleManifest.Error {
            XCTAssertEqual(error, .invalidArtifact(installed.manifest.assets.routing.filename))
            XCTAssertEqual(try children(destination), Set([output.lastPathComponent]))
            XCTAssertEqual(try Data(contentsOf: manifestPath), exportedManifest)
            XCTAssertEqual(try Data(contentsOf: note), originalNote)
        }
    }

    func testMatchingCatalogSummaryAloneDoesNotAuthorizeExport() async throws {
        let id = "seattle-portland-2026-11-29"
        let pinned = try XCTUnwrap(Bundle.main.url(forResource: id, withExtension: "json", subdirectory: "NearbyRegional"))
        let original = try RegionalBundleManifest.read(from: pinned)
        let catalog = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first { $0.id == id })
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let changedManifestFile = root.appendingPathComponent("manifest.json")
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: pinned)) as? [String: Any])
        fields["sourceSHA256"] = String(repeating: "0", count: 64)
        try JSONSerialization.data(withJSONObject: fields).write(to: changedManifestFile)
        let changed = try RegionalBundleManifest.read(from: changedManifestFile)
        XCTAssertNotEqual(changed, original)
        XCTAssertTrue(catalog.matches(changed))
        let unapproved = RegionalBundleStorage.Installed(id: UUID(), manifest: changed, isUsable: true)
        XCTAssertFalse(RegionalBundleStorage.canExport(unapproved))

        let destination = root.appendingPathComponent("Files", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let storage = RegionalBundleStorage(directory: root.appendingPathComponent("SourceBundles", isDirectory: true))
        do {
            _ = try await storage.export(unapproved, to: destination) { _ in }
            XCTFail("Expected export of an unapproved manifest to fail.")
        } catch {
            XCTAssertTrue(try children(destination).isEmpty)
        }
    }

    func testReadBackRejectsSameSizeChangesToRegionalMetadata() throws {
        let pinned = try XCTUnwrap(Bundle.main.url(forResource: "seattle-portland-2026-11-29", withExtension: "json",
                                                   subdirectory: "NearbyRegional"))
        let originalNotice = try XCTUnwrap(Bundle.main.url(forResource: "seattle-portland-NOTICE", withExtension: "md",
                                                           subdirectory: "NearbyRegional"))
        let installed = RegionalBundleStorage.Installed(id: UUID(), manifest: try RegionalBundleManifest.read(from: pinned),
                                                        isUsable: true)
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appendingPathComponent("manifest.json")
        let notice = root.appendingPathComponent("NOTICE.md")
        try Data(contentsOf: pinned).write(to: manifest)
        try Data(contentsOf: originalNotice).write(to: notice)

        try corruptFirstByte(of: notice)
        XCTAssertThrowsError(try RegionalBundleStorage.verifyExport(installed, at: root) { _ in
            XCTFail("Changed notices must be rejected before checking assets.")
        }) { error in
            XCTAssertTrue(error.localizedDescription.contains(notice.lastPathComponent))
        }

        try corruptFirstByte(of: notice)
        try corruptFirstByte(of: manifest)
        XCTAssertThrowsError(try RegionalBundleStorage.verifyExport(installed, at: root) { _ in
            XCTFail("Changed manifests must be rejected before checking assets.")
        }) { error in
            XCTAssertTrue(error.localizedDescription.contains(manifest.lastPathComponent))
        }
    }

    private func assertOfflineReadiness(_ output: URL, under root: URL, expected: RegionalBundleManifest) async throws {
        let bundleDirectory = root.appendingPathComponent("RestoredBundles", isDirectory: true)
        let restored = try await RegionalBundleStorage(directory: bundleDirectory).install(output)
        XCTAssertTrue(restored.isUsable)
        XCTAssertEqual(restored.manifest, expected)
        let maps = MapStorage(directory: root.appendingPathComponent("Maps"), bundledMap: nil,
                              bundleDirectory: bundleDirectory)
        let map = try await maps.current()
        XCTAssertEqual(map?.bounds, expected.assets.basemap?.bounds)
        XCTAssertEqual(map?.licenseURL, expected.assets.basemap?.licenseURL)

        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"), bundleDirectory: bundleDirectory)
        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routes"), bundleDirectory: bundleDirectory)
        let search = RegionalPlaceSearch(regions: try await places.installedIndexes())
        let oregon = try XCTUnwrap(search.search("12064 North Jantzen Beach Avenue", near: nil).first)
        let washington = try XCTUnwrap(search.search("Vancouver City Hall", near: nil).first)
        XCTAssertTrue(oregon.place.address.contains("Portland"))
        XCTAssertTrue(washington.place.address.contains("Vancouver"))
        XCTAssertEqual(oregon.region.metadata.license, "ODbL-1.0")
        let origin = MapRoute.Point(latitude: oregon.place.coordinate.latitude, longitude: oregon.place.coordinate.longitude)
        let destination = MapRoute.Point(latitude: washington.place.coordinate.latitude, longitude: washington.place.coordinate.longitude)
        for mode in MapTravelMode.allCases {
            let (route, pack) = try await routes.routeWithSource(from: origin, to: destination, mode: mode)
            XCTAssertEqual(pack.sourceSHA256, expected.sourceSHA256)
            XCTAssertEqual(pack.license, "ODbL-1.0")
            XCTAssertGreaterThan(route.meters, 1_000)
            XCTAssertLessThan(route.meters, 8_000)
            XCTAssertFalse(route.steps.isEmpty)
            XCTAssertTrue(route.points.contains {
                (45.618...45.621).contains($0.latitude) && (-122.676 ... -122.672).contains($0.longitude)
            }, mode.title)
        }
        try await RegionalBundleStorage(directory: bundleDirectory).remove(restored.id)
    }

    private func assertChild(_ child: URL, of destination: URL) throws {
        XCTAssertEqual(child.deletingLastPathComponent().standardizedFileURL.path, destination.standardizedFileURL.path)
        let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        XCTAssertEqual(values.isDirectory, true)
        XCTAssertEqual(values.isSymbolicLink, false)
        XCTAssertFalse(child.lastPathComponent.hasPrefix("."))
    }

    private func corruptFirstByte(of file: URL) throws {
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let first = try XCTUnwrap(handle.read(upToCount: 1)?.first)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data([first ^ 1]))
        try handle.synchronize()
    }

    private func children(_ directory: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private func temporaryDirectory() throws -> URL {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}

private final class ExportProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    var samples: [Double] { lock.withLock { values } }

    func record(_ value: Double) {
        lock.withLock { values.append(value) }
    }
}
