import Foundation
import XCTest
@testable import TinfoilKit

@MainActor
final class MapAreaDownloadTests: XCTestCase {
    func testInterruptedAreaResumesFromSavedTilesAfterRelaunch() async throws {
        let suite = "MapAreaDownloadTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let area = try XCTUnwrap(MapAreaSelection(
            viewport: .init(west: -122.34, south: 47.61, east: -122.339, north: 47.611, zoom: 15), detailZoom: 12
        ))
        let cache = TileFixture(availableDownloads: 4)
        let first = MapAreaDownload(defaults: defaults) { tile, _ in await cache.save(tile) }
        first.start(area)
        try await wait(for: .incomplete, on: first)
        let initialWrites = await cache.writeCount
        XCTAssertEqual(initialWrites, 4)
        XCTAssertEqual(first.selection, area)

        let reopened = MapAreaDownload(defaults: defaults) { tile, _ in await cache.save(tile) }
        XCTAssertEqual(reopened.status, .paused)
        XCTAssertEqual(reopened.selection, area)
        await cache.reconnect()
        reopened.resume()
        try await wait(for: .saved, on: reopened)
        let totalWrites = await cache.writeCount
        XCTAssertEqual(totalWrites, area.tileCount)
        XCTAssertNil(reopened.selection)
        XCTAssertNil(MapAreaDownload(defaults: defaults).selection)
    }

    func testPausingPreservesTheSelectionUntilDiscarded() async throws {
        let suite = "MapAreaDownloadTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let area = try XCTUnwrap(MapAreaSelection(
            viewport: .init(west: -122.34, south: 47.61, east: -122.339, north: 47.611, zoom: 15), detailZoom: 12
        ))
        let download = MapAreaDownload(defaults: defaults) { _, _ in
            try? await Task.sleep(for: .seconds(3))
            return .missing
        }
        download.start(area)
        download.pause()
        XCTAssertEqual(download.status, .paused)
        XCTAssertEqual(MapAreaDownload(defaults: defaults).selection, area)
        download.discard()
        XCTAssertNil(download.status)
        XCTAssertNil(MapAreaDownload(defaults: defaults).selection)
    }

    private func wait(for expected: MapAreaDownload.Status, on download: MapAreaDownload) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while download.status != expected, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(download.status, expected)
    }

    private actor TileFixture {
        private var tiles: Set<MapTile> = []
        private var availableDownloads: Int
        private(set) var writeCount = 0

        init(availableDownloads: Int) {
            self.availableDownloads = availableDownloads
        }

        func save(_ tile: MapTile) -> ExploredMapTiles.Outcome {
            if tiles.contains(tile) { return .available }
            guard availableDownloads > 0 else { return .missing }
            availableDownloads -= 1
            tiles.insert(tile)
            writeCount += 1
            return .saved
        }

        func reconnect() {
            availableDownloads = .max
        }
    }
}
