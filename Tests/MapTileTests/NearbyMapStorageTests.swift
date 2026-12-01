import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class NearbyMapStorageTests: XCTestCase {
    func testNearbyMapPersistsTrustedMetadataWithoutChangingSelection() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = fixtureMap()
        let edition = makeEdition(for: bytes)
        let folder = root.appendingPathComponent("Maps")
        let store = MapStorage(directory: folder, bundledMap: nil, nearbyEditions: [edition])
        let localFile = root.appendingPathComponent("Local map.pmtiles")
        try bytes.write(to: localFile)
        let selected = try await store.importMap(from: localFile)

        let received = root.appendingPathComponent("shared.zim")
        try bytes.write(to: received)
        let installed = try await store.installNearbyBasemap(edition, from: received)
        XCTAssertEqual(installed.archive.lastPathComponent, "\(edition.pin.sha256).pmtiles")
        XCTAssertEqual(installed.archive.deletingLastPathComponent().lastPathComponent, "Nearby")
        XCTAssertEqual(installed.title, edition.title)
        XCTAssertEqual(installed.attribution, edition.attribution)
        XCTAssertEqual(installed.licenseURL, edition.licenseURL)
        XCTAssertEqual(installed.bounds, edition.bounds)
        XCTAssertFalse(FileManager.default.fileExists(atPath: received.path))

        let reopened = MapStorage(directory: folder, bundledMap: nil, nearbyEditions: [edition])
        let ready = await reopened.nearbyBasemap(edition)
        let maps = try await reopened.installedMaps()
        let current = try await reopened.current()
        XCTAssertEqual(ready, installed)
        XCTAssertEqual(maps.map(\.id), [selected.id, installed.id])
        XCTAssertEqual(current?.id, selected.id)
        _ = try await reopened.selectMap(installed.id)
        try await reopened.removeMap(installed.id)
        let removed = await reopened.nearbyBasemap(edition)
        let fallback = try await reopened.current()
        XCTAssertNil(removed)
        XCTAssertEqual(fallback?.id, selected.id)

        try bytes.write(to: received)
        _ = try await reopened.installNearbyBasemap(edition, from: received)
        let activeAfterReceivingAgain = try await reopened.current()
        XCTAssertEqual(activeAfterReceivingAgain?.id, selected.id)
    }

    func testNearbyMapRejectsSubstitutedCatalogEntryAndWrongChecksum() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = fixtureMap()
        let edition = makeEdition(for: bytes)
        let altered = NearbyBasemapEdition(pin: edition.pin, title: "Altered title", bounds: edition.bounds,
                                          attribution: edition.attribution, licenseURL: edition.licenseURL)
        let store = MapStorage(directory: root.appendingPathComponent("Maps"), bundledMap: nil, nearbyEditions: [edition])
        let received = root.appendingPathComponent("shared.zim")
        try bytes.write(to: received)
        do {
            _ = try await store.installNearbyBasemap(altered, from: received)
            XCTFail("Catalog metadata substitution was accepted.")
        } catch OfflineMap.MapError.unlistedNearbyBasemap {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: received.path))

        var damaged = bytes
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: received)
        do {
            _ = try await store.installNearbyBasemap(edition, from: received)
            XCTFail("Same-size data with the wrong checksum was accepted.")
        } catch OfflineMap.MapError.nearbyChecksumMismatch {}
        let installed = try await store.installedMaps()
        XCTAssertTrue(installed.isEmpty)
    }

    func testNearbyMapRejectsInvalidLayoutAndMismatchedBoundsEvenWithPinnedBytes() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let received = root.appendingPathComponent("shared.zim")
        var wrongLayout = fixtureMap()
        wrongLayout[8] = 9
        for (bytes, edition) in [
            (wrongLayout, makeEdition(for: wrongLayout)),
            (fixtureMap(), makeEdition(for: fixtureMap(), bounds: .init(west: -123, south: 46, east: -122, north: 48)))
        ] {
            try bytes.write(to: received)
            let store = MapStorage(directory: root.appendingPathComponent("Maps"), bundledMap: nil, nearbyEditions: [edition])
            do {
                _ = try await store.installNearbyBasemap(edition, from: received)
                XCTFail("Invalid map layout or coverage was accepted.")
            } catch OfflineMap.MapError.invalidNearbyBasemap {}
            XCTAssertEqual(try Data(contentsOf: received), bytes)
            let installed = try await store.installedMaps()
            XCTAssertTrue(installed.isEmpty)
        }
    }

    func testNewVerifiedCopyReplacesDamagedInstalledBytes() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = fixtureMap()
        let edition = makeEdition(for: bytes)
        let store = MapStorage(directory: root.appendingPathComponent("Maps"), bundledMap: nil, nearbyEditions: [edition])
        let received = root.appendingPathComponent("shared.zim")
        try bytes.write(to: received)
        let first = try await store.installNearbyBasemap(edition, from: received)
        var damaged = bytes
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: first.archive)
        try bytes.write(to: received)

        let repaired = try await store.installNearbyBasemap(edition, from: received)
        XCTAssertEqual(repaired, first)
        XCTAssertEqual(try Data(contentsOf: repaired.archive), bytes)
        let installed = try await store.installedMaps()
        XCTAssertEqual(installed.count, 1)
    }

    private func makeFolder() throws -> URL {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeEdition(for bytes: Data, bounds: RoutingPack.Bounds = .init(
        west: -123, south: 47, east: -122, north: 48
    )) -> NearbyBasemapEdition {
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return NearbyBasemapEdition(
            pin: NearbyPublicManifest(id: "nearby-map-fixture-v1", byteCount: bytes.count, sha256: digest)!,
            title: "Nearby fixture", bounds: bounds, attribution: "© OpenStreetMap contributors",
            licenseURL: URL(string: "https://www.openstreetmap.org/copyright")!
        )
    }

    private func fixtureMap() -> Data {
        var map = Data(repeating: 0, count: 127)
        map.replaceSubrange(0..<7, with: "PMTiles".utf8)
        map[7] = 3
        map[8] = 127
        map[16] = 5
        map[56] = 132
        map[64] = 2
        map[72] = 1
        map[80] = 1
        map[88] = 1
        map[96] = 1
        map[97] = 1
        map[98] = 1
        map[99] = 1
        let coordinates: [(Int, Int32)] = [(102, -1_230_000_000), (106, 470_000_000),
                                          (110, -1_220_000_000), (114, 480_000_000)]
        for (offset, value) in coordinates {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { map.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        map.append(contentsOf: [1, 0, 1, 2, 1, 0x1a, 0])
        return map
    }
}
