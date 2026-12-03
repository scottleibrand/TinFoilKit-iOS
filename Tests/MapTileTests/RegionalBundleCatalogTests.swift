import Foundation
import XCTest
@testable import TinfoilKit

final class RegionalBundleCatalogTests: XCTestCase {
    private let digest = String(repeating: "a", count: 64)
    private let base = URL(string: "https://example.invalid/bundle/")!

    func testEntryRequiresExactIdentityAndThreeAssetByteCount() throws {
        let source = try RegionalBundleDownloadSource(url: base.appendingPathComponent("manifest.json").absoluteString,
                                                     sha256: digest)
        let entry = RegionalBundleCatalog.Entry(id: "fixture", region: "Synthetic region", edition: "fixture-v1",
                                                byteCount: 700, source: source)

        XCTAssertTrue(entry.matches(manifest()))
        XCTAssertFalse(entry.matches(manifest(region: "Other region")))
        XCTAssertFalse(entry.matches(manifest(edition: "fixture-v2")))
        XCTAssertFalse(entry.matches(manifest(version: 1)))
        XCTAssertFalse(entry.matches(manifest(includeBasemap: false)))
        XCTAssertFalse(entry.matches(manifest(placeBytes: 101)))
        XCTAssertFalse(entry.matches(manifest(placeBytes: .max)))
    }

    func testSetupStorageUsesOnlyAPinnedMatchingManifest() throws {
        let manifest = manifest()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: file)
        let hash = try RegionalDownloadState.hash(file, byteCount: Int64(data.count))
        let pin = RegionalDownloadState.hex(hash)

        func entry(pin: String, edition: String = "fixture-v1", bytes: Int64 = 700) throws -> RegionalBundleCatalog.Entry {
            let source = try RegionalBundleDownloadSource(
                url: base.appendingPathComponent("manifest.json").absoluteString, sha256: pin
            )
            return .init(id: "fixture", region: manifest.region, edition: edition, byteCount: bytes,
                         source: source, pinnedManifestFile: file)
        }

        XCTAssertEqual(try entry(pin: pin).setupStorageBytes, 1_600)
        XCTAssertEqual(try entry(pin: digest).setupStorageBytes, 2_100)
        XCTAssertEqual(try entry(pin: pin, edition: "wrong-edition").setupStorageBytes, 2_100)
        XCTAssertEqual(try entry(pin: pin, bytes: .max).setupStorageBytes, .max)
    }

    func testPublishedSetupStorageUsesPackagedRoutingSizes() throws {
        for entry in RegionalBundleCatalog.publishedEntries {
            let file = try XCTUnwrap(Bundle.main.url(forResource: entry.id, withExtension: "json",
                                                     subdirectory: "NearbyRegional"))
            let manifest = try RegionalBundleManifest.read(from: file, matchingSHA256: entry.source.sha256)
            XCTAssertEqual(entry.setupStorageBytes, 2 * entry.byteCount + manifest.assets.routing.byteCount, entry.id)
        }
    }

    func testInstallerReservationAccountsForBytesStillToDownloadAndRejectsOverflow() {
        XCTAssertEqual(RegionalBundleDownload.requiredStorageBytes(downloadBytes: 700, routingBytes: 200,
                                                                   remainingBytes: 500), 1_400)
        XCTAssertEqual(RegionalBundleDownload.requiredStorageBytes(downloadBytes: 700, routingBytes: 200,
                                                                   remainingBytes: 0), 900)
        XCTAssertNil(RegionalBundleDownload.requiredStorageBytes(downloadBytes: .max, routingBytes: 1,
                                                                 remainingBytes: 0))
        XCTAssertNil(RegionalBundleDownload.requiredStorageBytes(downloadBytes: .max, routingBytes: 0,
                                                                 remainingBytes: 1))
        XCTAssertNil(RegionalBundleDownload.requiredStorageBytes(downloadBytes: -1, routingBytes: 0,
                                                                 remainingBytes: 0))
    }

    func testRouteOffersOnlyBundlesCoveringBothEndpointsInSizeOrder() throws {
        let releases = RegionalBundleCatalog.publishedEntries
        let portland = try XCTUnwrap(releases.first { $0.id == "portland-2026-11-21" })
        let north = MapRoute.Point(latitude: 45.6254, longitude: -122.6755)
        let south = MapRoute.Point(latitude: 45.6107, longitude: -122.6743)
        let seattle = MapRoute.Point(latitude: 47.6062, longitude: -122.3321)
        let alternative = RegionalBundleCatalog.Entry(
            id: "larger", region: "Larger", edition: "1", byteCount: portland.byteCount + 1,
            source: portland.source, bounds: portland.bounds
        )
        let unknown = RegionalBundleCatalog.Entry(
            id: "unknown", region: "Unknown extent", edition: "1", byteCount: 1, source: portland.source
        )
        XCTAssertEqual(RegionalBundleCatalog.covering(north, south, in: [unknown, alternative, portland]).map(\.id),
                       [portland.id, alternative.id])
        XCTAssertTrue(RegionalBundleCatalog.covering(seattle, south, in: [portland]).isEmpty)
    }

    func testCatalogCoverageMustMatchTheVerifiedManifest() throws {
        let manifest = manifest()
        let source = try RegionalBundleDownloadSource(
            url: base.appendingPathComponent("manifest.json").absoluteString, sha256: digest
        )
        let bound = RegionalBundleCatalog.Entry(id: "fixture", region: manifest.region, edition: manifest.dataVersion,
                                                byteCount: 700, source: source, bounds: manifest.bounds)
        let wrong = RegionalBundleCatalog.Entry(
            id: "fixture", region: manifest.region, edition: manifest.dataVersion, byteCount: 700,
            source: source, bounds: .init(west: -122.010, south: 47.495, east: -121.999, north: 47.51)
        )
        XCTAssertTrue(bound.matches(manifest))
        XCTAssertFalse(wrong.matches(manifest))
    }

    func testMapCenterAndHomeMatchOnlyRegionsThatCoverThePoint() throws {
        let releases = RegionalBundleCatalog.publishedEntries
        let dc = try XCTUnwrap(releases.first { $0.id == "washington-dc-2026-11-30" })
        let center = MapRoute.Point(latitude: 38.8977, longitude: -77.0366)
        let larger = RegionalBundleCatalog.Entry(
            id: "larger", region: "Larger", edition: "1", byteCount: dc.byteCount + 1,
            source: dc.source, bounds: dc.bounds
        )
        XCTAssertEqual(RegionalBundleCatalog.covering(center, in: [larger] + releases).map(\.id),
                       [dc.id, larger.id])
        XCTAssertTrue(RegionalBundleCatalog.covering(nil, in: releases).isEmpty)
        XCTAssertTrue(RegionalBundleCatalog.covering(.init(latitude: 0, longitude: 0), in: releases).isEmpty)
    }

    #if DEBUG
    func testOnlyLiteralHTTPSLoopbackCanSupplyDebugFixture() throws {
        func fixture(_ url: String, sha256: String? = nil, bytes: String = "700") -> RegionalBundleCatalog.Entry? {
            RegionalBundleCatalog.fixtureEntry(arguments: [
                "-regionalCatalogFixtureURL", url, "-regionalCatalogFixtureSHA256", sha256 ?? digest,
                "-regionalCatalogFixtureBytes", bytes
            ])
        }

        let url = "https://127.0.0.1:8443/bundle/manifest.json"
        let entry = try XCTUnwrap(fixture(url))
        XCTAssertEqual(entry.id, "synthetic-regional-fixture")
        XCTAssertEqual(entry.source.url.absoluteString, url)
        XCTAssertEqual(entry.source.sha256, digest)
        XCTAssertTrue(entry.matches(manifest()))
        XCTAssertNotNil(fixture("https://[::1]:8443/bundle/manifest.json"))
        XCTAssertNil(fixture("http://127.0.0.1:8443/bundle/manifest.json"))
        XCTAssertNil(fixture("https://localhost:8443/bundle/manifest.json"))
        XCTAssertNil(fixture("https://127.0.0.1.example.invalid/bundle/manifest.json"))
        XCTAssertNil(fixture("https://user@127.0.0.1:8443/bundle/manifest.json"))
        XCTAssertNil(fixture("https://127.0.0.1:8443/bundle/other.json"))
        XCTAssertNil(fixture(url, sha256: "missing"))
        XCTAssertNil(fixture(url, bytes: "0"))
        XCTAssertNil(RegionalBundleCatalog.fixtureEntry(arguments: []))
    }
    #endif

    private func manifest(region: String = "Synthetic region", edition: String = "fixture-v1", version: Int = 2,
                          includeBasemap: Bool = true, placeBytes: Int64 = 100) -> RegionalBundleManifest {
        let bounds = RoutingPack.Bounds(west: -122.005, south: 47.496, east: -121.999, north: 47.504)
        let source = URL(string: "https://example.invalid/region.osm.pbf")!
        let license = URL(string: "https://www.openstreetmap.org/copyright")!
        let basemap = RegionalBundleManifest.Basemap(
            filename: "basemap.pmtiles", url: base.appendingPathComponent("basemap.pmtiles"), byteCount: 400,
            sha256: digest, dataVersion: "map-fixture-v2", source: source, license: "MIT", licenseURL: license,
            attribution: "Tinfoil Kit synthetic basemap fixture", bounds: bounds
        )
        let places = RegionalBundleManifest.Asset(filename: "places.sqlite", url: base.appendingPathComponent("places.sqlite"),
                                                 byteCount: placeBytes, sha256: digest)
        let routing = RegionalBundleManifest.Asset(filename: "routing.tfkroute", url: base.appendingPathComponent("routing.tfkroute"),
                                                  byteCount: 200, sha256: digest)
        return RegionalBundleManifest(
            schemaVersion: version, region: region, dataVersion: edition, source: source, sourceSHA256: digest,
            bounds: bounds, artifactBaseURL: base, attribution: "© OpenStreetMap contributors", license: "ODbL-1.0",
            licenseURL: license, assets: .init(places: places, routing: routing, basemap: includeBasemap ? basemap : nil)
        )
    }
}
