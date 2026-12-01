import Foundation
import XCTest
@testable import TinfoilKit
import ZIMArchive

final class PortableLibraryFolderTests: XCTestCase {
    func testMatchesKnownLocalArchivesUsingTheirActualSizes() throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let large = pack("large")
        let small = pack("small")
        let largeFile = root.appendingPathComponent("large.zim")
        let smallFile = root.appendingPathComponent("small.zim")
        try Data(repeating: 1, count: 1_000).write(to: largeFile)
        try Data(repeating: 2, count: 10).write(to: smallFile)
        try Data([3]).write(to: root.appendingPathComponent("another-book.zim"))
        try Data([3]).write(to: root.appendingPathComponent("incomplete.zim.partial"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked.zim"), withDestinationURL: largeFile)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("directory.zim"), withIntermediateDirectories: false)

        let matches = try PortableLibraryFolder.scan(
            root, catalog: [large, pack("directory"), pack("linked"), small, pack("incomplete"), small]
        ).packs
        XCTAssertEqual(matches.map(\.pack), [small, large])
        XCTAssertEqual(matches.map(\.bytes), [10, 1_000])
        XCTAssertEqual(matches.map(\.file), [smallFile, largeFile])
    }

    func testRejectsAFileInPlaceOfTheDirectory() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([1]).write(to: file)
        XCTAssertThrowsError(try PortableLibraryFolder.scan(file, catalog: [pack("existing")]))
    }

    func testScansBooksAndPublishedRegionalEditionsTogether() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = pack("starter")
        try Data([0]).write(to: root.appendingPathComponent("starter.zim"))
        let portland = root.appendingPathComponent("Portland edition", isDirectory: true)
        let duplicate = root.appendingPathComponent("Portland edition copy", isDirectory: true)
        try placeRegion("portland-2026-11-21", in: portland)
        try placeRegion("portland-2026-11-21", in: duplicate)
        try placeRegion("seattle-2026-11-21", in: root)

        let scan = try PortableLibraryFolder.scan(root, catalog: [book])

        XCTAssertEqual(scan.packs.map(\.pack), [book])
        XCTAssertEqual(scan.regions.map(\.id), ["portland-2026-11-21", "seattle-2026-11-21"])
        XCTAssertEqual(scan.regions.map(\.bytes), [293_367_270, 318_339_726])
        XCTAssertEqual(scan.regions.map { $0.folder.standardizedFileURL.path },
                       [portland, root].map { $0.standardizedFileURL.path })
        XCTAssertEqual(scan.regions.map(\.manifest.region), ["Portland area", "Seattle area"])
    }

    func testScanRejectsUnpinnedIncompleteAndLinkedRegions() throws {
        let root = try temporaryDirectory()
        let external = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: external)
        }
        let id = "portland-2026-11-21"
        let files = FileManager.default
        try placeRegion(id, in: external)
        let nested = root.appendingPathComponent("Nested", isDirectory: true)
            .appendingPathComponent("Region", isDirectory: true)
        try placeRegion(id, in: nested)
        try placeRegion(id, in: root.appendingPathComponent(".staging", isDirectory: true))
        try files.createSymbolicLink(at: root.appendingPathComponent("folder link"), withDestinationURL: external)

        let changed = root.appendingPathComponent("unpinned", isDirectory: true)
        try placeRegion(id, in: changed)
        let changedManifest = changed.appendingPathComponent("manifest.json")
        let original = try Data(contentsOf: changedManifest)
        try (original + Data([0x20])).write(to: changedManifest)
        XCTAssertEqual(try RegionalBundleManifest.read(from: changedManifest).region, "Portland area")

        let incomplete = root.appendingPathComponent("incomplete", isDirectory: true)
        try placeRegion(id, in: incomplete)
        try Data([0]).write(to: incomplete.appendingPathComponent("basemap.pmtiles"))

        let linked = root.appendingPathComponent("linked artifact", isDirectory: true)
        try placeRegion(id, in: linked)
        let linkedArtifact = linked.appendingPathComponent("places.sqlite")
        try files.removeItem(at: linkedArtifact)
        try files.createSymbolicLink(at: linkedArtifact, withDestinationURL: external.appendingPathComponent("places.sqlite"))

        let scan = try PortableLibraryFolder.scan(root, catalog: [])

        XCTAssertTrue(scan.regions.isEmpty)
        XCTAssertThrowsError(try PortableLibraryFolder.scan(root.appendingPathComponent("folder link"), catalog: []))
    }

    private func temporaryDirectory() throws -> URL {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func placeRegion(_ id: String, in folder: URL) throws {
        let source = try XCTUnwrap(Bundle.main.url(forResource: id, withExtension: "json", subdirectory: "NearbyRegional"))
        let manifest = try RegionalBundleManifest.read(from: source)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try files.copyItem(at: source, to: folder.appendingPathComponent("manifest.json"))
        for asset in manifest.assets.downloadFiles {
            // Candidate discovery only needs file lengths. The installer separately checks every digest.
            let file = folder.appendingPathComponent(asset.filename)
            XCTAssertTrue(files.createFile(atPath: file.path, contents: nil))
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            try output.truncate(atOffset: UInt64(asset.byteCount))
        }
    }

    private func pack(_ name: String) -> PublishedPack {
        PublishedPack(id: name, title: name, version: "2026-11", source: URL(string: "https://example.invalid/\(name).zim")!,
                      sha256: String(repeating: "a", count: 64), sizeEstimate: 99, attribution: "Fixture")
    }
}
