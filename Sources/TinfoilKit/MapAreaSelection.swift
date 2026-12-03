import Foundation

struct MapAreaSelection: Codable, Equatable, Sendable {
    static let detailZooms = 12...15
    static let maximumTileCount = 4_096
    private static let maximumLatitude = 85.05112878

    private let west: Double
    private let south: Double
    private let longitudeSpan: Double
    private let north: Double
    let detailZoom: Int

    init?(viewport: MapViewport, detailZoom: Int) {
        guard [viewport.west, viewport.east, viewport.south, viewport.north, viewport.zoom].allSatisfy(\.isFinite),
              (-90...90).contains(viewport.south), (-90...90).contains(viewport.north) else { return nil }
        let span = viewport.east - viewport.west
        guard span.isFinite, span != 0 else { return nil }
        let width = abs(span) >= 360 ? 360 : (span < 0 ? span + 360 : span)
        let remainder = viewport.west.truncatingRemainder(dividingBy: 360)
        let west = remainder < -180 ? remainder + 360 : (remainder >= 180 ? remainder - 360 : remainder)
        self.init(west: west, south: max(viewport.south, -Self.maximumLatitude), longitudeSpan: width,
                  north: min(viewport.north, Self.maximumLatitude), detailZoom: detailZoom)
    }

    private init?(west: Double, south: Double, longitudeSpan: Double, north: Double, detailZoom: Int) {
        guard (-180..<180).contains(west), (0...360).contains(longitudeSpan), longitudeSpan > 0,
              south >= -Self.maximumLatitude, north <= Self.maximumLatitude, north > south,
              Self.detailZooms.contains(detailZoom) else { return nil }
        self.west = west
        self.south = south
        self.longitudeSpan = longitudeSpan
        self.north = north
        self.detailZoom = detailZoom
        guard grids() != nil else { return nil }
    }

    private enum CodingKeys: String, CodingKey { case west, south, longitudeSpan, north, detailZoom }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let selection = try MapAreaSelection(
            west: values.decode(Double.self, forKey: .west),
            south: values.decode(Double.self, forKey: .south),
            longitudeSpan: values.decode(Double.self, forKey: .longitudeSpan),
            north: values.decode(Double.self, forKey: .north),
            detailZoom: values.decode(Int.self, forKey: .detailZoom)
        ) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid saved map area."))
        }
        self = selection
    }

    var tiles: [MapTile] {
        (grids() ?? []).flatMap { grid in
            grid.columns.flatMap { column in
                grid.rows.map { MapTile(zoom: grid.zoom, x: column % grid.side, y: $0) }
            }
        }
    }

    var tileCount: Int { (grids() ?? []).reduce(0) { $0 + $1.count } }

    private struct Grid {
        let zoom: Int
        let side: Int
        let columns: ClosedRange<Int>
        let rows: ClosedRange<Int>

        var count: Int { columns.count * rows.count }
    }

    private func grids() -> [Grid]? {
        func projectedRow(_ latitude: Double, side: Int) -> Double {
            let radians = latitude * .pi / 180
            return (1 - asinh(tan(radians)) / .pi) / 2 * Double(side)
        }
        var grids: [Grid] = []
        var count = 0
        for zoom in 0...detailZoom {
            let side = 1 << zoom
            let dimension = Double(side)
            let start = (west + 180) / 360 * dimension
            let end = start + longitudeSpan / 360 * dimension
            let left = min(side - 1, Int(floor(start)))
            let right = min(left + side - 1, max(left, Int(ceil(end)) - 1))
            let top = min(side - 1, max(0, Int(floor(projectedRow(north, side: side)))))
            let bottom = min(side - 1, max(top, Int(ceil(projectedRow(south, side: side))) - 1))
            let grid = Grid(zoom: zoom, side: side, columns: left...right, rows: top...bottom)
            guard grid.count <= Self.maximumTileCount - count else { return nil }
            count += grid.count
            grids.append(grid)
        }
        return grids
    }
}
