import Foundation
import XCTest
@testable import TinfoilKit

final class NewYorkCityRegionTests: XCTestCase {
    func testPublishedRegionSupportsOfflineSearchAndBridgeRoutes() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("New York City Regional Fixture", isDirectory: true)
        guard FileManager.default.fileExists(atPath: fixture.appendingPathComponent("manifest.json").path) else {
            throw XCTSkip("Stage the New York City bundle in New York City Regional Fixture.")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = root.appendingPathComponent("Bundles", isDirectory: true)
        let storage = RegionalBundleStorage(directory: bundles)
        let installed = try await storage.install(fixture)
        let entry = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first { $0.id == "new-york-city-2026-12-02" })
        _ = try RegionalBundleManifest.read(from: fixture.appendingPathComponent("manifest.json"),
                                            matchingSHA256: entry.source.sha256)
        XCTAssertTrue(entry.matches(installed.manifest))
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(installed.manifest.license, "ODbL-1.0")

        let basemap = try XCTUnwrap(try RegionalBundleStorage.editions(in: bundles).first?.basemap?.archive)
        let archive = PMTileArchive { offset, count in
            let file = try FileHandle(forReadingFrom: basemap)
            defer { try? file.close() }
            try file.seek(toOffset: offset)
            return try file.read(upToCount: count) ?? Data()
        }
        for tile in [MapTile(zoom: 6, x: 18, y: 24), MapTile(zoom: 15, x: 9647, y: 12320),
                     MapTile(zoom: 15, x: 9648, y: 12322), MapTile(zoom: 15, x: 9651, y: 12303),
                     MapTile(zoom: 15, x: 9641, y: 12328), MapTile(zoom: 15, x: 9656, y: 12315),
                     MapTile(zoom: 15, x: 9655, y: 12304)] {
            let data = try await archive.vectorTile(tile)
            XCTAssertFalse(data?.isEmpty ?? true, "Missing tile \(tile)")
        }

        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"), bundleDirectory: bundles)
        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routes"), bundleDirectory: bundles)
        let search = RegionalPlaceSearch(regions: try await places.installedIndexes())
        let newYork = MapRoute.Point(latitude: 40.851, longitude: -73.940)
        let newJersey = MapRoute.Point(latitude: 40.852, longitude: -73.967)
        for (query, latitude, longitude) in [("250 Broadway", 40.713, -74.008),
                                             ("89 Main Street Fort Lee", 40.851, -73.965)] {
            let matches = try search.search(query, near: nil)
            XCTAssertTrue(matches.contains {
                abs($0.place.coordinate.latitude - latitude) < 0.002 &&
                    abs($0.place.coordinate.longitude - longitude) < 0.002
            }, "Expected an address match for \(query)")
        }
        let hospitals = try search.nearest(.hospital, to: newYork.coordinate, limit: 1)
        XCTAssertLessThan(try XCTUnwrap(hospitals.first?.distanceMeters), 4_000)
        XCTAssertEqual(RegionalBundleCatalog.covering(newYork, newJersey).first?.id, entry.id)

        for (start, end) in [(newYork, newJersey), (newJersey, newYork)] {
            for mode in [MapTravelMode.walking, .driving] {
                let result = try await routes.routeWithSource(from: start, to: end, mode: mode)
                XCTAssertEqual(result.pack.sourceSHA256, installed.manifest.sourceSHA256)
                XCTAssertTrue((1_000...12_000).contains(result.route.meters))
                XCTAssertTrue(result.route.points.contains {
                    (40.849...40.855).contains($0.latitude) && (-73.956 ... -73.949).contains($0.longitude)
                }, "Expected the George Washington Bridge")
                XCTAssertFalse(result.route.steps.isEmpty)
            }
        }
        let walk = try await routes.routeWithSource(
            from: .init(latitude: 40.712, longitude: -74.004),
            to: .init(latitude: 40.698, longitude: -73.994), mode: .walking
        )
        XCTAssertTrue((1_300...4_000).contains(walk.route.meters))
        XCTAssertTrue(walk.route.points.contains {
            (40.704...40.707).contains($0.latitude) && (-73.999 ... -73.996).contains($0.longitude)
        }, "Expected the Brooklyn Bridge")
    }
}
