import Foundation
import XCTest
@testable import TinfoilKit

final class SanFranciscoBayAreaRegionTests: XCTestCase {
    func testPublishedRegionSupportsOfflineSearchAndBridgeRoutes() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("San Francisco Bay Area Regional Fixture",
                                                                    isDirectory: true)
        let manifestFile = fixture.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestFile.path) else {
            throw XCTSkip("Stage the San Francisco Bay Area edition in San Francisco Bay Area Regional Fixture.")
        }
        let catalog = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first {
            $0.id == "san-francisco-bay-area-2026-12-02"
        })
        let manifest = try RegionalBundleManifest.read(from: manifestFile, matchingSHA256: catalog.source.sha256)
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = root.appendingPathComponent("Bundles", isDirectory: true)
        let storage = RegionalBundleStorage(directory: bundles)
        let installed = try await storage.install(fixture)
        XCTAssertEqual(installed.manifest, manifest)
        XCTAssertTrue(catalog.matches(manifest))
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(manifest.license, "ODbL-1.0")

        let basemap = try XCTUnwrap(try RegionalBundleStorage.editions(in: bundles).first?.basemap?.archive)
        let archive = PMTileArchive { offset, count in
            let file = try FileHandle(forReadingFrom: basemap)
            defer { try? file.close() }
            try file.seek(toOffset: offset)
            return try file.read(upToCount: count) ?? Data()
        }
        let mapSamples = [
            ("Bay Area overview", MapTile(zoom: 6, x: 10, y: 24)),
            ("San Francisco", MapTile(zoom: 15, x: 5241, y: 12665)),
            ("Oakland", MapTile(zoom: 15, x: 5254, y: 12662)),
            ("San José", MapTile(zoom: 15, x: 5289, y: 12715)),
            ("San Rafael", MapTile(zoom: 15, x: 5230, y: 12642)),
            ("Redwood City", MapTile(zoom: 15, x: 5257, y: 12698))
        ]
        for (name, tile) in mapSamples {
            let data = try await archive.vectorTile(tile)
            XCTAssertFalse(data?.isEmpty ?? true, "Missing basemap tile for \(name)")
        }

        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"), bundleDirectory: bundles)
        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routes"), bundleDirectory: bundles)
        let search = RegionalPlaceSearch(regions: try await places.installedIndexes())
        let addresses = [
            ("505 Parnassus", 37.763, -122.458),
            ("1 Ogawa Plaza", 37.805, -122.273),
            ("200 Santa Clara", 37.338, -121.886)
        ]
        for (query, latitude, longitude) in addresses {
            let origin = MapRoute.Point(latitude: latitude, longitude: longitude)
            let matches = try search.search(query, near: origin.coordinate, limit: 80)
            XCTAssertTrue(matches.contains {
                !$0.place.address.isEmpty && abs($0.place.coordinate.latitude - latitude) < 0.003 &&
                    abs($0.place.coordinate.longitude - longitude) < 0.003
            }, "Expected address match for \(query)")
        }
        let parnassus = MapRoute.Point(latitude: 37.763, longitude: -122.458)
        let hospitals = try search.nearest(.hospital, to: parnassus.coordinate, limit: 1)
        XCTAssertLessThan(try XCTUnwrap(hospitals.first?.distanceMeters), 1_500)

        let welcomeCenter = MapRoute.Point(latitude: 37.8078, longitude: -122.4753)
        let vistaPoint = MapRoute.Point(latitude: 37.8323, longitude: -122.4792)
        let ferryBuilding = MapRoute.Point(latitude: 37.7955, longitude: -122.3937)
        let oakland = MapRoute.Point(latitude: 37.8053, longitude: -122.2726)
        let sanJose = MapRoute.Point(latitude: 37.3377, longitude: -121.8859)
        for (from, to) in [(welcomeCenter, vistaPoint), (vistaPoint, welcomeCenter)] {
            let walk = try await routes.routeWithSource(from: from, to: to, mode: .walking)
            XCTAssertEqual(walk.pack.sourceSHA256, manifest.sourceSHA256)
            XCTAssertTrue((2_000...5_500).contains(walk.route.meters))
            XCTAssertFalse(walk.route.steps.isEmpty)
            XCTAssertTrue(walk.route.points.contains {
                (37.817...37.826).contains($0.latitude) && (-122.481 ... -122.474).contains($0.longitude)
            }, "Expected the Golden Gate Bridge walk to cross midspan")
        }
        for (from, to) in [(ferryBuilding, oakland), (oakland, ferryBuilding)] {
            XCTAssertTrue(RegionalBundleCatalog.covering(from, to).contains { $0.id == catalog.id })
            let drive = try await routes.routeWithSource(from: from, to: to, mode: .driving)
            XCTAssertEqual(drive.pack.sourceSHA256, manifest.sourceSHA256)
            XCTAssertTrue((9_000...25_000).contains(drive.route.meters))
            XCTAssertFalse(drive.route.steps.isEmpty)
            XCTAssertTrue(drive.route.points.contains {
                (37.805...37.810).contains($0.latitude) && (-122.369 ... -122.364).contains($0.longitude)
            }, "Expected the Bay Bridge drive to reach Yerba Buena Island")
        }
        let peninsulaDrive = try await routes.routeWithSource(from: ferryBuilding, to: sanJose, mode: .driving)
        XCTAssertEqual(peninsulaDrive.pack.sourceSHA256, manifest.sourceSHA256)
        XCTAssertTrue((60_000...105_000).contains(peninsulaDrive.route.meters))
        XCTAssertFalse(peninsulaDrive.route.steps.isEmpty)
        XCTAssertTrue(peninsulaDrive.route.points.contains {
            (37.46...37.51).contains($0.latitude) && (-122.32 ... -122.18).contains($0.longitude)
        }, "Expected the San José drive to pass through the Peninsula")
    }
}
