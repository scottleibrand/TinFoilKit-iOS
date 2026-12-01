import Darwin
import Foundation
import XCTest
@testable import TinfoilKit

final class NearbyCorridorRelayTests: XCTestCase {
    @MainActor
    func testPublishedCorridorResumesInstallsAndRelaysEachAsset() async throws {
        let fixture = URL.documentsDirectory.appendingPathComponent("Seattle Portland Corridor Fixture", isDirectory: true)
        guard FileManager.default.fileExists(atPath: fixture.appendingPathComponent("manifest.json").path) else {
            throw XCTSkip("Stage the published corridor bundle in Seattle Portland Corridor Fixture.")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let editionID = "seattle-portland-2026-11-29"
        let basemap = try XCTUnwrap(NearbyBasemapCatalog.editions.first { $0.pin.id == "basemap-\(editionID)" })
        let places = try XCTUnwrap(NearbyRegionalCatalog.assets.first { $0.pin.id == "places-\(editionID)" })
        let routing = try XCTUnwrap(NearbyRegionalCatalog.assets.first { $0.pin.id == "routing-\(editionID)" })
        let bundleDirectory = root.appendingPathComponent("SenderBundles", isDirectory: true)
        let installed = try await RegionalBundleStorage(directory: bundleDirectory).install(fixture)
        XCTAssertTrue(installed.isUsable)
        XCTAssertEqual(places.manifest, installed.manifest)
        XCTAssertEqual(routing.manifest, installed.manifest)
        let basemapMetadata = try XCTUnwrap(installed.manifest.assets.basemap)
        XCTAssertEqual(basemap.pin.sha256, basemapMetadata.sha256)
        XCTAssertEqual(Int64(basemap.pin.byteCount), basemapMetadata.byteCount)

        let senderMaps = MapStorage(directory: root.appendingPathComponent("SenderMaps"), bundledMap: nil,
                                    bundleDirectory: bundleDirectory)
        let senderBasemaps = NearbyBasemapCatalog(maps: senderMaps, bundlesDirectory: bundleDirectory)
        let senderRegional = NearbyRegionalCatalog(
            places: RegionalPlaceStorage(directory: root.appendingPathComponent("SenderPlaces"),
                                         bundleDirectory: bundleDirectory),
            routes: RegionalRouteStore(directory: root.appendingPathComponent("SenderRoutes"),
                                       bundleDirectory: bundleDirectory)
        )
        let receiverMapDirectory = root.appendingPathComponent("ReceiverMaps")
        let receiverPlaceDirectory = root.appendingPathComponent("ReceiverPlaces")
        let receiverRouteDirectory = root.appendingPathComponent("ReceiverRoutes")
        let receiverBundleDirectory = root.appendingPathComponent("ReceiverBundles")
        let receiverBasemaps = NearbyBasemapCatalog(
            maps: MapStorage(directory: receiverMapDirectory, bundledMap: nil),
            bundlesDirectory: receiverBundleDirectory
        )
        let receiverPlaces = RegionalPlaceStorage(directory: receiverPlaceDirectory)
        let receiverRoutes = RegionalRouteStore(directory: receiverRouteDirectory)
        let receiverRegional = NearbyRegionalCatalog(places: receiverPlaces, routes: receiverRoutes)
        let stageDirectory = root.appendingPathComponent("NearbyStage", isDirectory: true)

        let basemapNeeded = await receiverBasemaps.needs(basemap.pin)
        XCTAssertTrue(basemapNeeded)
        let basemapFile = fixture.appendingPathComponent(basemapMetadata.filename)
        try await receive(
            basemap.pin, from: basemapFile, stageDirectory: stageDirectory, reservesIndexSpace: false
        ) { offset in
            try await self.basemapReader(senderBasemaps, pin: basemap.pin, offset: offset)
        } install: { staged in
            try await receiverBasemaps.install(basemap.pin, staged)
        }
        let reopenedMaps = MapStorage(directory: receiverMapDirectory, bundledMap: nil)
        let reopenedBasemaps = NearbyBasemapCatalog(maps: reopenedMaps, bundlesDirectory: receiverBundleDirectory)
        let receivedMap = await reopenedMaps.nearbyBasemap(basemap)
        XCTAssertEqual(receivedMap?.attribution, basemap.attribution)
        XCTAssertEqual(receivedMap?.licenseURL, basemap.licenseURL)
        XCTAssertEqual(receivedMap?.bounds, basemapMetadata.bounds)
        let basemapNeededAfter = await reopenedBasemaps.needs(basemap.pin)
        XCTAssertFalse(basemapNeededAfter)
        let basemapOffset = resumeOffset(for: basemap.pin)
        let relayedMap = try await basemapReader(reopenedBasemaps, pin: basemap.pin, offset: basemapOffset)
        try await assertSuffix(relayedMap, matches: basemapFile, at: basemapOffset)

        for asset in [places, routing] {
            let metadata = asset.kind == .places ? installed.manifest.assets.places : installed.manifest.assets.routing
            XCTAssertEqual(asset.pin.sha256, metadata.sha256)
            XCTAssertEqual(Int64(asset.pin.byteCount), metadata.byteCount)
            let required = await receiverRegional.needs(asset)
            XCTAssertTrue(required)
            let original = fixture.appendingPathComponent(metadata.filename)
            try await receive(
                asset.pin, from: original, stageDirectory: stageDirectory, reservesIndexSpace: asset.kind == .routing
            ) { offset in
                let reader = await senderRegional.reader(asset, offset: offset)
                return try XCTUnwrap(reader)
            } install: { staged in
                try await receiverRegional.install(asset, from: staged)
            }
        }

        let reopenedPlaces = RegionalPlaceStorage(directory: receiverPlaceDirectory)
        let reopenedRoutes = RegionalRouteStore(directory: receiverRouteDirectory)
        let reopenedRegional = NearbyRegionalCatalog(places: reopenedPlaces, routes: reopenedRoutes)
        for asset in [places, routing] {
            let required = await reopenedRegional.needs(asset)
            XCTAssertFalse(required)
            let offset = resumeOffset(for: asset.pin)
            let relayed = await reopenedRegional.reader(asset, offset: offset)
            let filename = asset.kind == .places ? places.manifest.assets.places.filename : routing.manifest.assets.routing.filename
            try await assertSuffix(XCTUnwrap(relayed), matches: fixture.appendingPathComponent(filename), at: offset)
        }

        let search = RegionalPlaceSearch(regions: try await reopenedPlaces.installedIndexes())
        let oregon = try XCTUnwrap(try search.search("12064 North Jantzen Beach Avenue", near: nil).first)
        let washington = try XCTUnwrap(try search.search("Vancouver City Hall", near: nil).first)
        XCTAssertTrue(oregon.place.address.contains("Portland"))
        XCTAssertTrue(washington.place.address.contains("Vancouver"))
        XCTAssertEqual(oregon.region.metadata.source, installed.manifest.source)
        XCTAssertEqual(oregon.region.metadata.license, installed.manifest.license)
        let origin = MapRoute.Point(latitude: oregon.place.coordinate.latitude, longitude: oregon.place.coordinate.longitude)
        let destination = MapRoute.Point(latitude: washington.place.coordinate.latitude, longitude: washington.place.coordinate.longitude)
        for mode in MapTravelMode.allCases {
            let (route, pack) = try await reopenedRoutes.routeWithSource(from: origin, to: destination, mode: mode)
            XCTAssertEqual(pack.sourceSHA256, installed.manifest.sourceSHA256)
            XCTAssertEqual(pack.license, "ODbL-1.0")
            XCTAssertGreaterThan(route.meters, 1_000)
            XCTAssertLessThan(route.meters, 8_000)
            XCTAssertFalse(route.steps.isEmpty)
            XCTAssertTrue(route.points.contains {
                (45.618...45.621).contains($0.latitude) && (-122.676 ... -122.672).contains($0.longitude)
            }, mode.title)
        }
    }

    @MainActor
    private func receive(
        _ pin: NearbyPublicManifest, from original: URL, stageDirectory: URL, reservesIndexSpace: Bool,
        reader open: (UInt64) async throws -> NearbyArchiveReader,
        install: (URL) async throws -> Void
    ) async throws {
        let staging = NearbyArchiveFiles(directory: stageDirectory)
        let total = UInt64(pin.byteCount)
        let startingOffset = try await staging.prepare(digest: pin.sha256, byteCount: total,
                                                       reservesIndexSpace: reservesIndexSpace)
        XCTAssertEqual(startingOffset, 0)

        // Seed the acknowledged prefix without replaying the full transfer for each published file.
        let checkpoint = stageDirectory.appendingPathComponent(pin.sha256).appendingPathExtension("zim")
        let cloned = original.path.withCString { source in
            checkpoint.path.withCString { destination in clonefile(source, destination, 0) == 0 }
        }
        if !cloned { try FileManager.default.copyItem(at: original, to: checkpoint) }
        let offset = resumeOffset(for: pin)
        let output = try FileHandle(forWritingTo: checkpoint)
        try output.truncate(atOffset: offset)
        try output.close()

        var resumed = try await staging.prepare(digest: pin.sha256, byteCount: total,
                                                reservesIndexSpace: reservesIndexSpace)
        XCTAssertEqual(resumed, offset)
        let reader = try await open(resumed)
        while let chunk = try await reader.nextChunk() {
            resumed = try await staging.append(chunk, at: resumed, digest: pin.sha256, byteCount: total)
        }
        XCTAssertEqual(resumed, total)
        let verified = try await staging.verifiedFile(digest: pin.sha256, byteCount: total)
        try await install(verified)
        XCTAssertFalse(FileManager.default.fileExists(atPath: checkpoint.path))
    }

    @MainActor
    private func basemapReader(
        _ catalog: NearbyBasemapCatalog, pin: NearbyPublicManifest, offset: UInt64
    ) async throws -> NearbyArchiveReader {
        let file = await catalog.source(pin)
        return try NearbyArchiveReader(file: XCTUnwrap(file), byteCount: UInt64(pin.byteCount), offset: offset)
    }

    private func resumeOffset(for pin: NearbyPublicManifest) -> UInt64 {
        UInt64(pin.byteCount - NearbyArchiveFiles.chunkBytes - 37)
    }

    private func assertSuffix(_ reader: NearbyArchiveReader, matches source: URL, at offset: UInt64) async throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try input.seek(toOffset: offset)
        var compared = 0
        while let chunk = try await reader.nextChunk() {
            XCTAssertEqual(chunk, try input.read(upToCount: chunk.count))
            compared += chunk.count
        }
        XCTAssertEqual(compared, NearbyArchiveFiles.chunkBytes + 37)
        XCTAssertTrue(try input.read(upToCount: 1)?.isEmpty ?? true)
    }
}
