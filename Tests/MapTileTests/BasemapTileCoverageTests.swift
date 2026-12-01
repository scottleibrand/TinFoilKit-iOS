import CoreLocation
import XCTest
@testable import TinfoilKit

final class BasemapTileCoverageTests: XCTestCase {
    func testStreetCoverageDoesNotCountAnOverviewTileInTheMissingCorner() async throws {
        let file = try fixture(
            tiles: [
                MapTile(zoom: 0, x: 0, y: 0),
                MapTile(zoom: 4, x: 6, y: 6),
                MapTile(zoom: 4, x: 7, y: 6),
                MapTile(zoom: 4, x: 6, y: 7)
            ],
            bounds: .init(west: -40, south: -2, east: 2, north: 37)
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let map = try OfflineMap(archive: file, title: "L-shaped fixture", requiresCompleteLayout: true)
        let inside = CLLocationCoordinate2D(latitude: 10, longitude: -35)
        let missing = CLLocationCoordinate2D(latitude: 10, longitude: -10)

        XCTAssertTrue(map.contains(missing), "The declared bounding box includes the missing corner.")
        let reader = PMTileArchive(url: file)
        let hasOverview = try await reader.contains(MapTile(zoom: 0, x: 0, y: 0))
        XCTAssertTrue(hasOverview)
        let hasDetail = try await BasemapTileCoverage.contains(inside, in: map)
        XCTAssertTrue(hasDetail)
        let hasMissingDetail = try await BasemapTileCoverage.contains(missing, in: map)
        XCTAssertFalse(hasMissingDetail)
        let excludedByBounds = CLLocationCoordinate2D(latitude: 30, longitude: -43)
        let hasDetailBeyondBounds = try await BasemapTileCoverage.contains(excludedByBounds, in: map)
        XCTAssertFalse(hasDetailBeyondBounds, "An intersecting tile does not extend coverage past the header.")

        let coverage = try await BasemapTileCoverage.read(for: map)
        XCTAssertEqual(coverage.zoom, 4)
        let indentationLatitude = latitude(atRow: 7)
        XCTAssertTrue(containsBoundary(coverage, latitude: 10, longitude: -22.5), "Missing corner's west edge")
        XCTAssertTrue(containsBoundary(coverage, latitude: indentationLatitude, longitude: -10), "Missing corner's north edge")
        XCTAssertFalse(containsBoundary(coverage, latitude: 30, longitude: -22.5), "The neighboring detail tiles share an internal edge.")
        XCTAssertFalse(containsBoundary(coverage, latitude: indentationLatitude, longitude: -35), "The neighboring detail tiles share an internal edge.")

        XCTAssertTrue(containsBoundary(coverage, latitude: 37, longitude: -35), "The north edge is clipped to the header.")
        XCTAssertTrue(containsBoundary(coverage, latitude: 30, longitude: -40), "The west edge is clipped to the header.")
        for point in coverage.lines.flatMap({ $0 }) {
            XCTAssertTrue((-40...2).contains(point.longitude))
            XCTAssertTrue((-2...37).contains(point.latitude))
        }
    }

    func testFootprintPreservesAnInteriorTileHole() async throws {
        let tiles = (6...8).flatMap { column in
            (6...8).filter { row in column != 7 || row != 7 }.map { MapTile(zoom: 4, x: column, y: $0) }
        }
        let file = try fixture(tiles: tiles, bounds: .init(west: -46, south: -23, east: 23, north: 42))
        defer { try? FileManager.default.removeItem(at: file) }
        let map = try OfflineMap(archive: file, title: "Ring fixture", requiresCompleteLayout: true)
        let missing = CLLocationCoordinate2D(latitude: 10, longitude: -10)
        let hasDetail = try await BasemapTileCoverage.contains(missing, in: map)
        XCTAssertFalse(hasDetail)
        let coverage = try await BasemapTileCoverage.read(for: map)
        XCTAssertEqual(coverage.zoom, 4)
        XCTAssertTrue(containsBoundary(coverage, latitude: 10, longitude: -22.5))
        XCTAssertTrue(containsBoundary(coverage, latitude: 10, longitude: 0))
        XCTAssertTrue(containsBoundary(coverage, latitude: latitude(atRow: 7), longitude: -10))
        XCTAssertTrue(containsBoundary(coverage, latitude: latitude(atRow: 8), longitude: -10))
        XCTAssertFalse(containsBoundary(coverage, latitude: 30, longitude: 0), "The ring's north segment has no interior seams.")
        XCTAssertTrue(containsBoundary(coverage, latitude: 30, longitude: 22.5), "The ring retains its exterior outline.")
    }

    func testBundledSeattleStreetCoverageCanBeReadFromTheLocalArchive() async throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "seattle", withExtension: "pmtiles", subdirectory: "map-assets"))
        let map = try OfflineMap(archive: file, title: "Seattle", requiresCompleteLayout: true)
        let firstHill = CLLocationCoordinate2D(latitude: 47.608680, longitude: -122.322662)
        let hasDetail = try await BasemapTileCoverage.contains(firstHill, in: map)
        XCTAssertTrue(hasDetail)
        let coverage = try await BasemapTileCoverage.read(for: map)
        XCTAssertLessThanOrEqual(coverage.zoom, Int(map.maxZoom))
        XCTAssertFalse(coverage.lines.isEmpty)
    }

    private func latitude(atRow row: Int) -> Double {
        atan(sinh(.pi * (1 - 2 * Double(row) / 16))) * 180 / .pi
    }

    private func containsBoundary(_ coverage: BasemapTileCoverage, latitude: Double, longitude: Double) -> Bool {
        let tolerance = 0.000_001
        return coverage.lines.contains { line in
            zip(line, line.dropFirst()).contains { start, end in
                let vertical = abs(start.longitude - longitude) < tolerance && abs(end.longitude - longitude) < tolerance
                let horizontal = abs(start.latitude - latitude) < tolerance && abs(end.latitude - latitude) < tolerance
                return (vertical && (min(start.latitude, end.latitude)...max(start.latitude, end.latitude)).contains(latitude))
                    || (horizontal && (min(start.longitude, end.longitude)...max(start.longitude, end.longitude)).contains(longitude))
            }
        }
    }

    /// A small PMTiles v3 archive with an uncompressed, shared vector tile payload.
    private func fixture(tiles: [MapTile], bounds: RoutingPack.Bounds) throws -> URL {
        let tileIDs = tiles.map(\.id).sorted()
        let deltas = zip(tileIDs, [0] + tileIDs).map { current, previous in current - previous }
        let tilePayload = Data([0x1a, 0])
        let count = tileIDs.count
        var root = varints([UInt64(count)] + deltas)
        root.append(varints(Array(repeating: 1, count: count)))
        root.append(varints(Array(repeating: UInt64(tilePayload.count), count: count)))
        root.append(varints(Array(repeating: 1, count: count)))
        let metadata = Data(#"{"vector_layers":[]}"#.utf8)
        let payloadOffset = 127 + root.count + metadata.count
        var header = Data(repeating: 0, count: 127)
        header.replaceSubrange(0..<8, with: Array("PMTiles".utf8) + [3])
        let values = [127, root.count, 127 + root.count, metadata.count, payloadOffset, 0,
                      payloadOffset, tilePayload.count, count, count, 1]
        for (index, value) in values.enumerated() {
            let offset = 8 + 8 * index
            withUnsafeBytes(of: UInt64(value).littleEndian) { header.replaceSubrange(offset..<(offset + 8), with: $0) }
        }
        let zooms = tiles.map(\.zoom)
        header.replaceSubrange(97...101, with: [1, 1, 1, UInt8(zooms.min() ?? 0), UInt8(zooms.max() ?? 0)])
        for (index, coordinate) in [bounds.west, bounds.south, bounds.east, bounds.north].enumerated() {
            let offset = 102 + 4 * index
            withUnsafeBytes(of: Int32((coordinate * 10_000_000).rounded()).littleEndian) {
                header.replaceSubrange(offset..<(offset + 4), with: $0)
            }
        }
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("pmtiles")
        try (header + root + metadata + tilePayload).write(to: file)
        return file
    }

    private func varints(_ values: [UInt64]) -> Data {
        var encoded = Data()
        for value in values {
            var remaining = value
            while remaining >= 128 {
                encoded.append(UInt8(remaining & 127) | 128)
                remaining >>= 7
            }
            encoded.append(UInt8(remaining))
        }
        return encoded
    }
}
