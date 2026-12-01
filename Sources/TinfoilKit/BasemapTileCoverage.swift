import CoreLocation
import Foundation

/// The outline of the stored basemap tiles at one native archive zoom.
struct BasemapTileCoverage: Equatable, Sendable {
    let zoom: Int
    let lines: [[MapRoute.Point]]

    private static let maximumCandidates = 32_768
    private static let maximumLatitude = atan(sinh(Double.pi)) * 180 / .pi

    static func contains(_ coordinate: CLLocationCoordinate2D, in map: OfflineMap) async throws -> Bool {
        try Task.checkCancellation()
        guard map.archive.isFileURL else { throw OfflineMap.MapError.invalidArchive }
        guard CLLocationCoordinate2DIsValid(coordinate), map.contains(coordinate),
              (-maximumLatitude...maximumLatitude).contains(coordinate.latitude),
              let grid = Grid(zoom: Int(map.maxZoom), bounds: map.bounds) else { return false }
        return try await PMTileArchive(url: map.archive).contains(grid.tile(at: coordinate))
    }

    static func read(for map: OfflineMap) async throws -> Self {
        try Task.checkCancellation()
        guard map.archive.isFileURL else { throw OfflineMap.MapError.invalidArchive }
        let maximumZoom = Int(map.maxZoom)
        guard let finest = Grid(zoom: maximumZoom, bounds: map.bounds) else {
            return Self(zoom: maximumZoom, lines: [])
        }
        var grid = finest
        while grid.count > maximumCandidates, let parent = Grid(zoom: grid.zoom - 1, bounds: map.bounds) {
            grid = parent
        }
        let archive = PMTileArchive(url: map.archive)
        // Visit the tiles in PMTiles directory order to reuse each decoded leaf.
        let sortedTiles = grid.rows.flatMap { row in
            grid.columns.map { column in
                let tile = MapTile(zoom: grid.zoom, x: column, y: row)
                return (tile, tile.id)
            }
        }.sorted { $0.1 < $1.1 }
        var occupied = Set<MapTile>()
        for (tile, _) in sortedTiles {
            try Task.checkCancellation()
            if try await archive.contains(tile) { occupied.insert(tile) }
        }
        let lines = try grid.outline(of: occupied)
        return Self(zoom: grid.zoom, lines: lines)
    }

    private struct Grid {
        let zoom: Int
        let bounds: RoutingPack.Bounds
        let side: Int
        let columns: ClosedRange<Int>
        let rows: ClosedRange<Int>

        var count: Int { columns.count * rows.count }

        init?(zoom: Int, bounds: RoutingPack.Bounds) {
            let south = max(bounds.south, -BasemapTileCoverage.maximumLatitude)
            let north = min(bounds.north, BasemapTileCoverage.maximumLatitude)
            guard (0...30).contains(zoom), south < north else { return nil }
            self.zoom = zoom
            self.bounds = .init(west: bounds.west, south: south, east: bounds.east, north: north)
            let side = 1 << zoom
            self.side = side
            columns = Self.indices(from: Self.longitudeFraction(bounds.west), to: Self.longitudeFraction(bounds.east), side: side)
            rows = Self.indices(from: Self.latitudeFraction(north), to: Self.latitudeFraction(south), side: side)
        }

        private static func longitudeFraction(_ longitude: Double) -> Double { (longitude + 180) / 360 }

        private static func latitudeFraction(_ latitude: Double) -> Double {
            (1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2
        }

        private static func indices(from start: Double, to end: Double, side: Int) -> ClosedRange<Int> {
            let first = min(side - 1, max(0, Int(floor(start * Double(side)))))
            let last = min(side - 1, max(first, Int(ceil(end * Double(side))) - 1))
            return first...last
        }

        func tile(at coordinate: CLLocationCoordinate2D) -> MapTile {
            let x = Int(floor(Self.longitudeFraction(coordinate.longitude) * Double(side)))
            let y = Int(floor(Self.latitudeFraction(coordinate.latitude) * Double(side)))
            // A point on the eastern or southern header edge belongs to the boundary tile.
            return MapTile(zoom: zoom, x: min(columns.upperBound, max(columns.lowerBound, x)),
                           y: min(rows.upperBound, max(rows.lowerBound, y)))
        }

        func outline(of occupied: Set<MapTile>) throws -> [[MapRoute.Point]] {
            guard !occupied.isEmpty else { return [] }
            func hasTile(_ column: Int, _ row: Int) -> Bool {
                occupied.contains(MapTile(zoom: zoom, x: column, y: row))
            }

            // A grid edge is part of the boundary only when one of its two tiles is present.
            // Emit each contiguous collinear run once. Missing tiles leave visible holes.
            var lines: [[MapRoute.Point]] = []
            for row in rows.lowerBound...(rows.upperBound + 1) {
                try Task.checkCancellation()
                for run in Self.runs(in: columns, where: { hasTile($0, row - 1) != hasTile($0, row) }) {
                    lines.append(horizontalLine(row: row, columns: run))
                }
            }
            for column in columns.lowerBound...(columns.upperBound + 1) {
                try Task.checkCancellation()
                for run in Self.runs(in: rows, where: { hasTile(column - 1, $0) != hasTile(column, $0) }) {
                    lines.append([point(column: column, row: run.lowerBound), point(column: column, row: run.upperBound)])
                }
            }
            return lines
        }

        private static func runs(in indices: ClosedRange<Int>, where predicate: (Int) -> Bool) -> [Range<Int>] {
            var result: [Range<Int>] = []
            var start: Int?
            for index in indices {
                if predicate(index) {
                    if start == nil { start = index }
                } else if let beginning = start {
                    result.append(beginning..<index)
                    start = nil
                }
            }
            if let start { result.append(start..<(indices.upperBound + 1)) }
            return result
        }

        private func point(column: Int, row: Int) -> MapRoute.Point {
            let longitude = Double(column) / Double(side) * 360 - 180
            let latitude = atan(sinh(.pi * (1 - 2 * Double(row) / Double(side)))) * 180 / .pi
            return MapRoute.Point(latitude: min(bounds.north, max(bounds.south, latitude)),
                                  longitude: min(bounds.east, max(bounds.west, longitude)))
        }

        private func horizontalLine(row: Int, columns: Range<Int>) -> [MapRoute.Point] {
            let start = point(column: columns.lowerBound, row: row)
            let end = point(column: columns.upperBound, row: row)
            // Include intermediate vertices so globally spanning arcs do not wrap at ±180°.
            let segments = max(1, Int(ceil((end.longitude - start.longitude) / 90)))
            return (0...segments).map { index in
                if index == segments { return end }
                let longitude = start.longitude + (end.longitude - start.longitude) * Double(index) / Double(segments)
                return MapRoute.Point(latitude: start.latitude, longitude: longitude)
            }
        }
    }
}
