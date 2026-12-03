import Foundation
import XCTest
@testable import TinfoilKit

final class BaySacramentoCorridorTests: XCTestCase {
    private static let corridorID = "bay-sacramento-2026-12-02"
    private static let bayID = "san-francisco-bay-area-2026-12-02"
    private static let sanFrancisco = MapRoute.Point(latitude: 37.7955, longitude: -122.3937)
    private static let oakland = MapRoute.Point(latitude: 37.8053, longitude: -122.2726)
    private static let sacramento = MapRoute.Point(latitude: 38.5768, longitude: -121.4944)

    func testCatalogOffersCorridorForSacramentoWhileKeepingSmallerBayEdition() throws {
        let catalog = RegionalBundleCatalog.publishedEntries
        let corridor = try XCTUnwrap(catalog.first { $0.id == Self.corridorID })
        XCTAssertEqual(corridor.region, "Bay Area–Sacramento corridor")
        let expectedBounds = RoutingPack.Bounds(west: -123.05, south: 37.15, east: -121.15, north: 38.85)
        XCTAssertEqual(corridor.bounds, expectedBounds)

        for (origin, destination) in [(Self.sanFrancisco, Self.sacramento), (Self.sacramento, Self.sanFrancisco)] {
            let choices = RegionalBundleCatalog.covering(origin, destination, in: catalog)
            XCTAssertEqual(choices.first?.id, corridor.id)
            XCTAssertFalse(choices.contains { $0.id == Self.bayID })
        }
        let bayChoices = RegionalBundleCatalog.covering(Self.sanFrancisco, Self.oakland, in: catalog)
        XCTAssertEqual(bayChoices.first?.id, Self.bayID)
        XCTAssertTrue(bayChoices.contains { $0.id == corridor.id })
    }

    func testPublishedCorridorSupportsOfflinePlacesTilesAndRoutes() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("Bay Area Sacramento Corridor Fixture",
                                                                    isDirectory: true)
        guard FileManager.default.fileExists(atPath: fixture.path) else {
            throw XCTSkip("Stage the published corridor bundle in Bay Area Sacramento Corridor Fixture.")
        }
        let catalog = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first { $0.id == Self.corridorID })
        let manifest = try RegionalBundleManifest.read(from: fixture.appendingPathComponent("manifest.json"),
                                                       matchingSHA256: catalog.source.sha256)
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundles = root.appendingPathComponent("Bundles", isDirectory: true)
        let storage = RegionalBundleStorage(directory: bundles)
        let installed = try await storage.install(fixture, matchingManifestSHA256: catalog.source.sha256)
        XCTAssertEqual(installed.manifest, manifest)
        XCTAssertTrue(catalog.matches(manifest))
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(manifest.license, "ODbL-1.0")
        XCTAssertTrue(manifest.attribution.contains("OpenStreetMap contributors"))

        let basemap = try XCTUnwrap(try RegionalBundleStorage.editions(in: bundles).first?.basemap?.archive)
        let archive = PMTileArchive { offset, count in
            let file = try FileHandle(forReadingFrom: basemap)
            defer { try? file.close() }
            try file.seek(toOffset: offset)
            return try file.read(upToCount: count) ?? Data()
        }
        let samples = [
            ("corridor overview", MapTile(zoom: 6, x: 10, y: 24)),
            ("San Francisco", MapTile(zoom: 15, x: 5243, y: 12663)),
            ("Vallejo", MapTile(zoom: 15, x: 5255, y: 12627)),
            ("Davis", MapTile(zoom: 15, x: 5302, y: 12576)),
            ("Sacramento", MapTile(zoom: 15, x: 5325, y: 12572)),
            ("Tower Bridge", MapTile(zoom: 15, x: 5324, y: 12572))
        ]
        for (name, tile) in samples {
            let data = try await archive.vectorTile(tile)
            XCTAssertFalse(data?.isEmpty ?? true, "Missing basemap tile for \(name)")
        }

        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"), bundleDirectory: bundles)
        let search = RegionalPlaceSearch(regions: try await places.installedIndexes())
        let parnassus = MapRoute.Point(latitude: 37.763, longitude: -122.458)
        let addresses = try search.search("505 Parnassus", near: parnassus.coordinate, limit: 80)
        XCTAssertTrue(addresses.contains {
            !$0.place.address.isEmpty && abs($0.place.coordinate.latitude - parnassus.latitude) < 0.003 &&
                abs($0.place.coordinate.longitude - parnassus.longitude) < 0.003
        })
        let capitol = try search.search("California State Capitol", near: Self.sacramento.coordinate, limit: 80)
        XCTAssertTrue(capitol.contains {
            abs($0.place.coordinate.latitude - Self.sacramento.latitude) < 0.005 &&
                abs($0.place.coordinate.longitude - Self.sacramento.longitude) < 0.005
        })
        let medicalCenter = MapRoute.Point(latitude: 38.5549, longitude: -121.4552)
        let hospitals = try search.nearest(.hospital, to: medicalCenter.coordinate, limit: 1)
        XCTAssertLessThan(try XCTUnwrap(hospitals.first?.distanceMeters), 1_500)

        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routes"), bundleDirectory: bundles)
        let pinnedGraph = try XCTUnwrap(NearbyRegionalCatalog.assets.first {
            $0.pin.id == "routing-" + Self.corridorID
        }?.routeGraphSHA256)
        for (origin, destination) in [(Self.sanFrancisco, Self.sacramento), (Self.sacramento, Self.sanFrancisco)] {
            let drive = try await routes.routeWithSource(from: origin, to: destination, mode: .driving)
            XCTAssertEqual(drive.pack.sourceSHA256, manifest.sourceSHA256)
            XCTAssertEqual(drive.pack.graphSHA256, pinnedGraph)
            XCTAssertTrue((110_000...180_000).contains(drive.route.meters))
            XCTAssertFalse(drive.route.steps.isEmpty)
            XCTAssertTrue(drive.route.points.contains {
                (38.35...38.56).contains($0.latitude) && (-122.02 ... -121.69).contains($0.longitude)
            }, "Expected the route to continue beyond the smaller Bay edition toward Sacramento")
        }

        let westBank = MapRoute.Point(latitude: 38.5808, longitude: -121.5118)
        let eastBank = MapRoute.Point(latitude: 38.58035, longitude: -121.5059)
        for (origin, destination) in [(westBank, eastBank), (eastBank, westBank)] {
            let walk = try await routes.routeWithSource(from: origin, to: destination, mode: .walking)
            XCTAssertEqual(walk.pack.sourceSHA256, manifest.sourceSHA256)
            XCTAssertTrue((350...2_000).contains(walk.route.meters))
            XCTAssertFalse(walk.route.steps.isEmpty)
            XCTAssertTrue(walk.route.points.contains {
                (38.5800...38.5811).contains($0.latitude) && (-121.5092 ... -121.5075).contains($0.longitude)
            }, "Expected the walking route to cross Tower Bridge")
        }
    }
}
