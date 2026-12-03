import XCTest
@testable import TinfoilKit

final class MapAreaSelectionTests: XCTestCase {
    func testNeighborhoodIncludesOverviewAndEveryLevelThroughStreetDetail() throws {
        let viewport = MapViewport(west: -122.35, south: 47.59, east: -122.32, north: 47.63, zoom: 13.5)
        let selection = try XCTUnwrap(MapAreaSelection(viewport: viewport, detailZoom: 15))
        let tiles = selection.tiles

        XCTAssertEqual(selection.detailZoom, 15)
        XCTAssertEqual(selection.tileCount, tiles.count)
        XCTAssertEqual(tiles.first, MapTile(zoom: 0, x: 0, y: 0))
        XCTAssertEqual(Set(tiles.map(\.zoom)), Set(0...15))
        XCTAssertEqual(Set(tiles).count, tiles.count)
        XCTAssertTrue(tiles.allSatisfy { tile in
            let side = 1 << tile.zoom
            return (0..<side).contains(tile.x) && (0..<side).contains(tile.y)
        })
        XCTAssertLessThan(tiles.count, MapAreaSelection.maximumTileCount)
    }

    func testDatelineTilesMatchAnUnwrappedViewportAndStayUnique() throws {
        let crossing = MapViewport(west: 179.99, south: 0.01, east: -179.99, north: 0.02, zoom: 14)
        let unwrapped = MapViewport(west: 179.99, south: 0.01, east: 180.01, north: 0.02, zoom: 14)
        let first = try XCTUnwrap(MapAreaSelection(viewport: crossing, detailZoom: 14))
        let second = try XCTUnwrap(MapAreaSelection(viewport: unwrapped, detailZoom: 14))
        let tiles = first.tiles

        XCTAssertEqual(tiles, second.tiles)
        XCTAssertEqual(Set(tiles).count, tiles.count)
        XCTAssertEqual(Set(tiles.filter { $0.zoom == 14 }.map(\.x)), [0, (1 << 14) - 1])
    }

    func testOversizeAndInvalidAreasAreRejected() {
        let world = MapViewport(west: -540, south: -40, east: 540, north: 40, zoom: 1)
        let neighborhood = MapViewport(west: -122.35, south: 47.59, east: -122.32, north: 47.63, zoom: 13)
        let invalid = MapViewport(west: -122.35, south: 47.59, east: .infinity, north: 47.63, zoom: 13)
        let inverted = MapViewport(west: -122.35, south: 47.63, east: -122.32, north: 47.59, zoom: 13)

        XCTAssertNil(MapAreaSelection(viewport: world, detailZoom: 12))
        XCTAssertNil(MapAreaSelection(viewport: neighborhood, detailZoom: 11))
        XCTAssertNil(MapAreaSelection(viewport: neighborhood, detailZoom: 16))
        XCTAssertNil(MapAreaSelection(viewport: invalid, detailZoom: 13))
        XCTAssertNil(MapAreaSelection(viewport: inverted, detailZoom: 13))
    }

    func testPersistedBoundsRecomputeTilesAndOversizeRecordsCannotDecode() throws {
        let viewport = MapViewport(west: -122.35, south: 47.59, east: -122.32, north: 47.63, zoom: 13)
        let selection = try XCTUnwrap(MapAreaSelection(viewport: viewport, detailZoom: 15))
        let encoded = try JSONEncoder().encode(selection)
        let restored = try JSONDecoder().decode(MapAreaSelection.self, from: encoded)
        XCTAssertEqual(restored, selection)
        XCTAssertEqual(restored.tiles, selection.tiles)

        let invalid = Data(#"{"west":-180,"south":-80,"longitudeSpan":360,"north":80,"detailZoom":15}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(MapAreaSelection.self, from: invalid))
    }
}
