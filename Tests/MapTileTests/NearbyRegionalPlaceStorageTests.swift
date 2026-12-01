import CryptoKit
import Foundation
import SQLite3
import XCTest
@testable import TinfoilKit

final class NearbyRegionalPlaceStorageTests: XCTestCase {
    func testReceivesPlacesWithoutChangingActiveIndex() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent("Places", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let checkpoint = root.appendingPathComponent("checkpoint.zim")
        try makeIndex(at: checkpoint, region: "A nearby region")
        let edition = try makeEdition(for: checkpoint, region: "A nearby region")
        let storage = RegionalPlaceStorage(directory: directory, nearbyEditions: [edition])
        let importedFile = root.appendingPathComponent("Imported.sqlite")
        try makeIndex(at: importedFile, region: "Z imported region")
        let imported = try await storage.install(importedFile)

        try await storage.installNearbyIndex(edition, from: checkpoint)
        XCTAssertFalse(FileManager.default.fileExists(atPath: checkpoint.path))
        let reopened = RegionalPlaceStorage(directory: directory, nearbyEditions: [edition])
        let available = try await reopened.installedIndexes()
        let received = try XCTUnwrap(available.first { $0.metadata.region == "A nearby region" })
        XCTAssertEqual(received.id, "nearby-\(edition.pin.sha256).sqlite")
        XCTAssertNil(received.bundleID)
        XCTAssertEqual(try received.index.search("hospital").first?.name, "Fixture Hospital")
        let pinnedFile = await reopened.nearbyIndex(for: edition)
        XCTAssertEqual(pinnedFile, received.index.file)
        let selected = try await reopened.current()
        XCTAssertEqual(selected?.id, imported.id)

        // A standalone index is the implicit selection once the old marker is gone.
        try FileManager.default.removeItem(at: directory.appendingPathComponent("latest-imported"))
        let fallback = try await reopened.current()
        XCTAssertEqual(fallback?.id, imported.id)
        try await reopened.remove(received.id)
        let removed = await reopened.nearbyIndex(for: edition)
        XCTAssertNil(removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: received.index.file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.index.file.path))
    }

    func testRejectsUnknownWrongHashWrongMetadataAndCancelledCheckpoints() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent("Places", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let checkpoint = root.appendingPathComponent("checkpoint.zim")
        try makeIndex(at: checkpoint, region: "Fixture")
        let edition = try makeEdition(for: checkpoint, region: "Fixture")
        let wrongRegion = try makeEdition(for: checkpoint, region: "Different region")
        let storage = RegionalPlaceStorage(directory: directory, nearbyEditions: [edition])
        let metadataCheck = RegionalPlaceStorage(directory: directory, nearbyEditions: [wrongRegion])

        do {
            try await storage.installNearbyIndex(wrongRegion, from: checkpoint)
            XCTFail("An unlisted edition was installed")
        } catch RegionalPlaceStorage.NearbyIndexError.unlisted {}
        do {
            try await metadataCheck.installNearbyIndex(wrongRegion, from: checkpoint)
            XCTFail("An index with the wrong region was installed")
        } catch RegionalBundleManifest.Error.metadataMismatch("places.sqlite") {}
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await storage.installNearbyIndex(edition, from: checkpoint)
        }
        do {
            try await task.value
            XCTFail("A cancelled checkpoint was installed")
        } catch is CancellationError {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: checkpoint.path))

        var damaged = try Data(contentsOf: checkpoint)
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: checkpoint)
        do {
            try await storage.installNearbyIndex(edition, from: checkpoint)
            XCTFail("A modified checkpoint was installed")
        } catch RegionalPlaceStorage.NearbyIndexError.checksumMismatch {}
        let indexes = try await storage.installedIndexes()
        XCTAssertTrue(indexes.isEmpty)
    }

    private func makeEdition(for file: URL, region: String) throws -> NearbyRegionalAsset {
        let bytes = try Data(contentsOf: file)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let base = try XCTUnwrap(URL(string: "https://example.org/"))
        let licenseURL = try XCTUnwrap(URL(string: "https://www.openstreetmap.org/copyright"))
        let pin = try XCTUnwrap(NearbyPublicManifest(id: "places-fixture", byteCount: bytes.count, sha256: hash))
        let places = RegionalBundleManifest.Asset(filename: "places.sqlite", url: base.appendingPathComponent("places.sqlite"),
                                                 byteCount: Int64(bytes.count), sha256: hash)
        let routing = RegionalBundleManifest.Asset(filename: "routing.tfkroute", url: base.appendingPathComponent("routing.tfkroute"),
                                                  byteCount: 1, sha256: String(repeating: "0", count: 64))
        let manifest = RegionalBundleManifest(
            schemaVersion: 1, region: region, dataVersion: "fixture-v1", source: base.appendingPathComponent("map.osm.pbf"),
            sourceSHA256: routing.sha256, bounds: .init(west: 9, south: 44, east: 11, north: 46), artifactBaseURL: base,
            attribution: "© OpenStreetMap contributors", license: "ODbL-1.0", licenseURL: licenseURL,
            assets: .init(places: places, routing: routing)
        )
        return NearbyRegionalAsset(pin: pin, kind: .places, title: region, manifest: manifest, routeGraphSHA256: nil)
    }

    private func makeIndex(at file: URL, region: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        let sql = """
            PRAGMA application_id = 0x54464B50;
            PRAGMA user_version = 1;
            CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT INTO metadata VALUES ('region', '\(region)'), ('source', 'https://example.org/map.osm.pbf'),
                ('attribution', '© OpenStreetMap contributors'), ('license', 'ODbL-1.0'), ('dataVersion', 'fixture-v1'),
                ('licenseURL', 'https://www.openstreetmap.org/copyright'), ('placeCount', '1'), ('bounds', '9,44,11,46');
            CREATE TABLE places (id INTEGER PRIMARY KEY, title TEXT, category TEXT, category_words TEXT,
                address TEXT, latitude REAL, longitude REAL);
            CREATE VIRTUAL TABLE place_search USING fts5(title, category_words, address);
            CREATE VIRTUAL TABLE place_bounds USING rtree(id, min_latitude, max_latitude, min_longitude, max_longitude);
            INSERT INTO places VALUES (1, 'Fixture Hospital', 'hospital', 'Hospital', '', 45, 10);
            INSERT INTO place_search VALUES ('Fixture Hospital', 'Hospital', '');
            INSERT INTO place_bounds VALUES (1, 45, 45, 10, 10);
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
}
