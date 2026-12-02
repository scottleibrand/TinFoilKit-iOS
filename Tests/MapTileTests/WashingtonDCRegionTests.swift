import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class WashingtonDCRegionTests: XCTestCase {
    func testPublishedRegionSearchesAndRoutesAcrossJurisdictions() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("Washington DC Regional Fixture", isDirectory: true)
        let manifestFile = fixture.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestFile.path) else {
            throw XCTSkip("Stage the Washington, DC bundle in Washington DC Regional Fixture.")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleDirectory = root.appendingPathComponent("Bundles", isDirectory: true)
        let storage = RegionalBundleStorage(directory: bundleDirectory)
        let installed = try await storage.install(fixture)
        let catalog = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first { $0.id == "washington-dc-2026-11-30" })
        let manifestHash = SHA256.hash(data: try Data(contentsOf: manifestFile)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(manifestHash, catalog.source.sha256)
        XCTAssertTrue(catalog.matches(installed.manifest))
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(installed.manifest.license, "ODbL-1.0")

        let basemap = try XCTUnwrap(try RegionalBundleStorage.editions(in: bundleDirectory).first?.basemap?.archive)
        let archive = PMTileArchive { offset, count in
            let file = try FileHandle(forReadingFrom: basemap)
            defer { try? file.close() }
            try file.seek(toOffset: offset)
            return try file.read(upToCount: count) ?? Data()
        }
        for tile in [MapTile(zoom: 6, x: 18, y: 24), MapTile(zoom: 15, x: 9374, y: 12536),
                     MapTile(zoom: 15, x: 9369, y: 12537), MapTile(zoom: 15, x: 9366, y: 12525)] {
            let data = try await archive.vectorTile(tile)
            XCTAssertFalse(data?.isEmpty ?? true, "Missing tile \(tile)")
        }

        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"), bundleDirectory: bundleDirectory)
        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routes"), bundleDirectory: bundleDirectory)
        let search = RegionalPlaceSearch(regions: try await places.installedIndexes())
        let georgetown = try point("Georgetown Waterfront Park", in: search, near: (38.904, -77.063))
        let rosslyn = try point("1735 North Lynn Street", in: search, near: (38.896, -77.071))
        let bethesda = try point("7117 Arlington Road", in: search, near: (38.981, -77.098))
        _ = try point("1041 Wisconsin Avenue Northwest", in: search, near: (38.903, -77.062))
        let hospital = try search.nearest(.hospital, to: georgetown.coordinate, limit: 1)
        XCTAssertLessThan(try XCTUnwrap(hospital.first?.distanceMeters), 5_000)
        XCTAssertEqual(RegionalBundleCatalog.covering(georgetown, rosslyn).first?.id, catalog.id)
        XCTAssertEqual(RegionalBundleCatalog.covering(bethesda, georgetown).first?.id, catalog.id)

        for (start, end) in [(georgetown, rosslyn), (rosslyn, georgetown)] {
            let walk = try await routes.routeWithSource(from: start, to: end, mode: .walking)
            XCTAssertEqual(walk.pack.sourceSHA256, installed.manifest.sourceSHA256)
            XCTAssertTrue((400...5_000).contains(walk.route.meters))
            XCTAssertTrue(walk.route.points.contains {
                (38.9010...38.9035).contains($0.latitude) && (-77.0706 ... -77.0689).contains($0.longitude)
            })
            XCTAssertFalse(walk.route.steps.isEmpty)
            let drive = try await routes.routeWithSource(from: start, to: end, mode: .driving)
            XCTAssertTrue((400...10_000).contains(drive.route.meters))
            XCTAssertFalse(drive.route.steps.isEmpty)
        }
        let marylandToDC = try await routes.routeWithSource(from: bethesda, to: georgetown, mode: .driving)
        XCTAssertTrue((4_000...16_000).contains(marylandToDC.route.meters))
        XCTAssertFalse(marylandToDC.route.steps.isEmpty)
    }

    private func point(_ query: String, in search: RegionalPlaceSearch,
                       near expected: (latitude: Double, longitude: Double)) throws -> MapRoute.Point {
        let matches = try search.search(query, near: nil)
        let place = try XCTUnwrap(matches.first {
            abs($0.place.coordinate.latitude - expected.latitude) < 0.015 &&
                abs($0.place.coordinate.longitude - expected.longitude) < 0.015
        }?.place, "Expected \(query) in the regional place index")
        return .init(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
    }
}
