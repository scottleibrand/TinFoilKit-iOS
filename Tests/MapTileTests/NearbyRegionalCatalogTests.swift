import CryptoKit
import Foundation
import XCTest
@testable import TinfoilKit

final class NearbyRegionalCatalogTests: XCTestCase {
    func testPublishedPinsAndNoticesAreBundledTogether() throws {
        let assets = NearbyRegionalCatalog.assets
        XCTAssertEqual(assets.map(\.pin.id), [
            "places-seattle-2026-11-21", "routing-seattle-2026-11-21",
            "places-portland-2026-11-21", "routing-portland-2026-11-21",
            "places-seattle-portland-2026-11-29", "routing-seattle-portland-2026-11-29",
            "places-washington-dc-2026-11-30", "routing-washington-dc-2026-11-30",
            "places-new-york-city-2026-12-02", "routing-new-york-city-2026-12-02",
            "places-san-francisco-bay-area-2026-12-02", "routing-san-francisco-bay-area-2026-12-02",
            "places-bay-sacramento-2026-12-02", "routing-bay-sacramento-2026-12-02"
        ])
        XCTAssertEqual(NearbyBasemapCatalog.editions.map(\.pin.id), [
            "basemap-seattle-2026-11-21", "basemap-portland-2026-11-21",
            "basemap-seattle-portland-2026-11-29", "basemap-washington-dc-2026-11-30",
            "basemap-new-york-city-2026-12-02", "basemap-san-francisco-bay-area-2026-12-02",
            "basemap-bay-sacramento-2026-12-02"
        ])
        for region in ["seattle", "portland", "seattle-portland", "washington-dc", "new-york-city",
                       "san-francisco-bay-area", "bay-sacramento"] {
            let notice = try XCTUnwrap(Bundle.main.url(forResource: region + "-NOTICE", withExtension: "md",
                                                       subdirectory: "NearbyRegional"))
            let text = try String(contentsOf: notice, encoding: .utf8)
            XCTAssertTrue(text.contains("© OpenStreetMap contributors"))
            XCTAssertTrue(text.contains("https://opendatacommons.org/licenses/odbl/1-0/"))
        }
        for asset in assets {
            let published = asset.kind == .places ? asset.manifest.assets.places : asset.manifest.assets.routing
            XCTAssertEqual(Int64(asset.pin.byteCount), published.byteCount)
            XCTAssertEqual(asset.pin.sha256, published.sha256)
            XCTAssertEqual(asset.manifest.license, "ODbL-1.0")
        }
        for edition in NearbyBasemapCatalog.editions {
            let id = String(edition.pin.id.dropFirst("basemap-".count))
            let pin = try XCTUnwrap(assets.first { $0.pin.id == "places-" + id })
            let basemap = try XCTUnwrap(pin.manifest.assets.basemap)
            XCTAssertEqual(edition.pin.sha256, basemap.sha256)
            XCTAssertEqual(Int64(edition.pin.byteCount), basemap.byteCount)
            XCTAssertEqual(edition.bounds, basemap.bounds)
            XCTAssertEqual(edition.title, pin.manifest.region)
        }
    }

    func testReaderVerifiesCombinedBytesAndResumesOnEitherSideOfPrefix() async throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let header = Data("header".utf8)
        let body = Data("route graph".utf8)
        let archive = header + body
        try body.write(to: file)
        let hash = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        for offset in [0, header.count - 1, header.count, header.count + 1] {
            let reader = try NearbyArchiveReader(file: file, byteCount: UInt64(archive.count),
                                                 offset: UInt64(offset), prefix: header, verifying: hash)
            var received = Data()
            while let chunk = try await reader.nextChunk() { received.append(chunk) }
            XCTAssertEqual(received, Data(archive.dropFirst(offset)))
        }
        XCTAssertThrowsError(try NearbyArchiveReader(
            file: file, byteCount: UInt64(archive.count), offset: UInt64(header.count),
            prefix: Data("HEADER".utf8), verifying: hash
        )) {
            XCTAssertEqual($0 as? NearbyArchiveFiles.TransferError, .checksumMismatch)
        }
    }

    @MainActor
    func testPublishedPortlandReceiptsCanSearchRouteAndRelay() async throws {
        let published = URL.documentsDirectory.appendingPathComponent("Nearby Portland Fixture", isDirectory: true)
        guard FileManager.default.fileExists(atPath: published.appendingPathComponent("places.sqlite").path),
              FileManager.default.fileExists(atPath: published.appendingPathComponent("routing.tfkroute").path) else {
            throw XCTSkip("Stage the published Portland places.sqlite and routing.tfkroute in Nearby Portland Fixture.")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let places = RegionalPlaceStorage(directory: root.appendingPathComponent("Places"))
        let routes = RegionalRouteStore(directory: root.appendingPathComponent("Routing"))
        let catalog = NearbyRegionalCatalog(places: places, routes: routes)
        let assets = NearbyRegionalCatalog.assets.filter { $0.manifest.region == "Portland area" }
        XCTAssertEqual(assets.count, 2)

        for asset in assets {
            let metadata = asset.kind == .places ? asset.manifest.assets.places : asset.manifest.assets.routing
            let releaseFile = published.appendingPathComponent(metadata.filename)
            let staged = root.appendingPathComponent(asset.pin.sha256).appendingPathExtension("zim")
            try files.copyItem(at: releaseFile, to: staged)
            let needsBefore = await catalog.needs(asset)
            XCTAssertTrue(needsBefore)
            try await catalog.install(asset, from: staged)
            XCTAssertFalse(files.fileExists(atPath: staged.path))
            let needsAfter = await catalog.needs(asset)
            XCTAssertFalse(needsAfter)

            let offset: UInt64 = 4 * 1024 * 1024 + 19
            let available = await catalog.reader(asset, offset: offset)
            let reader = try XCTUnwrap(available)
            let first = try await reader.nextChunk()
            let chunk = try XCTUnwrap(first)
            let original = try FileHandle(forReadingFrom: releaseFile)
            defer { try? original.close() }
            try original.seek(toOffset: offset)
            XCTAssertEqual(chunk, try original.read(upToCount: chunk.count))
        }

        let indexes = try await places.installedIndexes()
        let search = RegionalPlaceSearch(regions: indexes)
        let cityHall = try XCTUnwrap(search.search("Portland City Hall", near: nil).first?.place)
        let hospital = try XCTUnwrap(search.search("Legacy Good Samaritan", near: nil).first?.place)
        XCTAssertTrue(cityHall.name.contains("Portland City Hall"))
        XCTAssertTrue(hospital.name.contains("Legacy Good Samaritan"))
        let nearest = try search.nearest(.hospital, to: hospital.coordinate, limit: 1)
        XCTAssertFalse(nearest.isEmpty)
        for mode in [MapTravelMode.walking, .driving] {
            let route = try await routes.route(
                from: .init(latitude: cityHall.coordinate.latitude, longitude: cityHall.coordinate.longitude),
                to: .init(latitude: hospital.coordinate.latitude, longitude: hospital.coordinate.longitude),
                mode: mode
            )
            XCTAssertGreaterThan(route.meters, 500)
            XCTAssertFalse(route.steps.isEmpty)
        }
        let manifest = try XCTUnwrap(assets.first?.manifest)
        try await assertPortlandCrossStateRoutes(search: search, routes: routes, manifest: manifest)
    }

    private func assertPortlandCrossStateRoutes(
        search: RegionalPlaceSearch, routes: RegionalRouteStore, manifest: RegionalBundleManifest
    ) async throws {
        let oregon = try XCTUnwrap(search.search("12064 North Jantzen Beach Avenue", near: nil).first)
        let washington = try XCTUnwrap(search.search("Vancouver City Hall", near: nil).first)
        XCTAssertTrue(oregon.place.address.contains("Portland"))
        XCTAssertTrue(washington.place.address.contains("Vancouver"))

        for match in [oregon, washington] {
            let metadata = match.region.metadata
            XCTAssertEqual(metadata.source, manifest.source)
            XCTAssertEqual(metadata.attribution, "© OpenStreetMap contributors")
            XCTAssertEqual(metadata.license, "ODbL-1.0")
        }

        for (start, end) in [(oregon, washington), (washington, oregon)] {
            let origin = MapRoute.Point(latitude: start.place.coordinate.latitude, longitude: start.place.coordinate.longitude)
            let destination = MapRoute.Point(latitude: end.place.coordinate.latitude, longitude: end.place.coordinate.longitude)
            for mode in [MapTravelMode.walking, .driving] {
                let (route, pack) = try await routes.routeWithSource(from: origin, to: destination, mode: mode)
                XCTAssertEqual(pack.region, manifest.region)
                XCTAssertEqual(pack.source, manifest.source)
                XCTAssertEqual(pack.attribution, "© OpenStreetMap contributors")
                XCTAssertEqual(pack.license, "ODbL-1.0")
                XCTAssertGreaterThan(route.meters, 1_000)
                XCTAssertLessThan(route.meters, 8_000)
                XCTAssertFalse(route.steps.isEmpty)

                let first = try XCTUnwrap(route.points.first)
                let last = try XCTUnwrap(route.points.last)
                XCTAssertEqual(first.latitude, origin.latitude, accuracy: 0.003)
                XCTAssertEqual(first.longitude, origin.longitude, accuracy: 0.003)
                XCTAssertEqual(last.latitude, destination.latitude, accuracy: 0.003)
                XCTAssertEqual(last.longitude, destination.longitude, accuracy: 0.003)
                // The center of the Columbia River span of the Interstate Bridge.
                XCTAssertTrue(route.points.contains {
                    (45.618...45.621).contains($0.latitude) && (-122.676 ... -122.672).contains($0.longitude)
                }, "\(mode.title) from \(start.place.name) to \(end.place.name)")
            }
        }
    }
}
