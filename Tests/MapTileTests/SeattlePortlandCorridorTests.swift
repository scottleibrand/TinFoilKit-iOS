import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class SeattlePortlandCorridorTests: XCTestCase {
    func testCorridorConnectsSeattleAndPortlandAndWalksAcrossTheColumbia() async throws {
        let source = URL.documentsDirectory.appendingPathComponent("Seattle Portland Corridor Fixture", isDirectory: true)
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("manifest.json").path) else {
            throw XCTSkip("Stage the corridor regional bundle in Seattle Portland Corridor Fixture.")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleDirectory = root.appendingPathComponent("Bundles", isDirectory: true)
        let storage = RegionalBundleStorage(directory: bundleDirectory)
        let installed = try await storage.install(source)
        let catalog = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first {
            $0.id == "seattle-portland-2026-11-29"
        })
        let manifestBytes = try Data(contentsOf: source.appendingPathComponent("manifest.json"))
        let hash = SHA256.hash(data: manifestBytes).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hash, catalog.source.sha256)
        XCTAssertTrue(catalog.matches(installed.manifest))
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(installed.manifest.region, "Seattle–Portland corridor")
        XCTAssertEqual(installed.manifest.license, "ODbL-1.0")
        XCTAssertTrue(installed.manifest.attribution.contains("OpenStreetMap contributors"))
        XCTAssertNotNil(installed.manifest.assets.basemap)

        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"), bundleDirectory: bundleDirectory)
        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routes"), bundleDirectory: bundleDirectory)
        let indexes = try await places.installedIndexes()
        let search = RegionalPlaceSearch(regions: indexes)
        let seattle = try point("Seattle City Hall", in: search, latitude: 47.604, longitude: -122.33)
        let portland = try point("Portland City Hall", in: search, latitude: 45.515, longitude: -122.678)
        let vancouver = try point("Vancouver City Hall", in: search, latitude: 45.625, longitude: -122.676)
        let jantzen = try point("12064 North Jantzen Beach Avenue", in: search, latitude: 45.611, longitude: -122.674)
        XCTAssertEqual(RegionalBundleCatalog.covering(seattle, portland, in: RegionalBundleCatalog.publishedEntries)
            .first?.id, catalog.id)

        for (origin, destination) in [(seattle, portland), (portland, seattle)] {
            let drive = try await routes.routeWithSource(from: origin, to: destination, mode: .driving)
            XCTAssertEqual(drive.pack.sourceSHA256, installed.manifest.sourceSHA256)
            XCTAssertGreaterThan(drive.route.meters, 200_000)
            XCTAssertLessThan(drive.route.meters, 400_000)
            XCTAssertTrue(drive.route.points.contains { (46.5...47).contains($0.latitude) })
            XCTAssertFalse(drive.route.steps.isEmpty)
        }

        for (origin, destination) in [(jantzen, vancouver), (vancouver, jantzen)] {
            let walk = try await routes.routeWithSource(from: origin, to: destination, mode: .walking)
            XCTAssertEqual(walk.pack.sourceSHA256, installed.manifest.sourceSHA256)
            XCTAssertGreaterThan(walk.route.meters, 1_000)
            XCTAssertLessThan(walk.route.meters, 6_000)
            XCTAssertTrue(walk.route.points.contains {
                (45.614...45.620).contains($0.latitude) && (-122.680 ... -122.673).contains($0.longitude)
            })
            XCTAssertFalse(walk.route.steps.isEmpty)
        }
    }

    private func point(_ query: String, in search: RegionalPlaceSearch, latitude: Double,
                       longitude: Double) throws -> MapRoute.Point {
        let matches = try search.search(query, near: nil)
        let match = matches.first { result in
            let nearbyLatitude = abs(result.place.coordinate.latitude - latitude) < 0.015
            let nearbyLongitude = abs(result.place.coordinate.longitude - longitude) < 0.015
            return nearbyLatitude && nearbyLongitude
        }
        let place = try XCTUnwrap(match?.place, "Expected \(query) in the corridor place database")
        return .init(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
    }
}
