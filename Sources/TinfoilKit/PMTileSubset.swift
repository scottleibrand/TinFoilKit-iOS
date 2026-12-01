import Foundation

/// Builds a standalone PMTiles v3 vector archive from the tiles intersecting a region.
enum PMTileSubset {
    struct Source: Sendable {
        let metadata: Data
        let minZoom: Int
        let maxZoom: Int
        let tileCompression: UInt8
    }

    struct Blob: Hashable, Sendable {
        let offset: UInt64
        let length: Int
    }

    enum SubsetError: LocalizedError {
        case invalidBounds, tooManyTiles, noDetail, invalidArchive

        var errorDescription: String? {
            switch self {
            case .invalidBounds: return "Choose an area within the map’s latitude and longitude limits."
            case .tooManyTiles: return "Choose a smaller area to copy street-level detail."
            case .noDetail: return "The desktop map has no street-level tiles in this area."
            case .invalidArchive: return "The desktop map archive is invalid or incompatible."
            }
        }
    }

    static let maximumCandidates = 12_000
    private static let maximumRead = 2 * 1_024 * 1_024
    private static let maximumLatitude = 85.05112878
    private static let headerLength = 127

    private struct Grid {
        let zoom: Int
        let columns: ClosedRange<Int>
        let rows: ClosedRange<Int>

        var count: Int { columns.count * rows.count }
    }

    private struct Entry {
        let id: UInt64
        var run: UInt64
        let length: UInt64
        let offset: UInt64
    }

    static func candidateTileCount(bounds: RoutingPack.Bounds, minZoom: Int, maxZoom: Int) throws -> Int {
        try grids(bounds: bounds, minZoom: minZoom, maxZoom: maxZoom).reduce(0) { $0 + $1.count }
    }

    static func write(from archive: PMTileArchive, bounds: RoutingPack.Bounds, to output: URL,
                      progress: (@Sendable (Double) -> Void)? = nil) async throws {
        try Task.checkCancellation()
        let source = try await archive.subsetDescription()
        guard source.tileCompression == 1 || source.tileCompression == 2 else { throw SubsetError.invalidArchive }
        let grids = try grids(bounds: bounds, minZoom: source.minZoom, maxZoom: source.maxZoom)
        let candidateCount = grids.reduce(0) { $0 + $1.count }
        var candidates: [(tile: MapTile, id: UInt64)] = []
        candidates.reserveCapacity(candidateCount)
        for grid in grids {
            for column in grid.columns {
                for row in grid.rows {
                    let tile = MapTile(zoom: grid.zoom, x: column, y: row)
                    candidates.append((tile, tile.id))
                }
            }
        }
        candidates.sort { $0.id < $1.id }

        var matches: [(id: UInt64, blob: Blob)] = []
        var firstZoom: Int?
        var lastZoom: Int?
        progress?(0)
        for (index, candidate) in candidates.enumerated() {
            try Task.checkCancellation()
            if let blob = try await archive.subsetBlob(for: candidate.tile) {
                guard blob.length > 0, blob.length <= maximumRead,
                      blob.offset <= UInt64.max - UInt64(blob.length) else {
                    throw SubsetError.invalidArchive
                }
                matches.append((candidate.id, blob))
                firstZoom = firstZoom ?? candidate.tile.zoom
                lastZoom = candidate.tile.zoom
            }
            if index.isMultiple(of: 128) {
                progress?(0.2 * Double(index) / Double(candidateCount))
            }
        }
        guard let minZoom = firstZoom, lastZoom == source.maxZoom else { throw SubsetError.noDetail }
        let maxZoom = source.maxZoom
        let metadata = try metadata(from: source, bounds: bounds, minZoom: minZoom, maxZoom: maxZoom)
        let uniqueBlobs = Set(matches.map { $0.blob })
        let blobs = uniqueBlobs.sorted { left, right in
            left.offset == right.offset ? left.length < right.length : left.offset < right.offset
        }
        var blobOffsets: [Blob: UInt64] = [:]
        var totalBytes: UInt64 = 0
        for blob in blobs {
            blobOffsets[blob] = totalBytes
            totalBytes += UInt64(blob.length)
        }
        var entries: [Entry] = []
        for match in matches {
            guard let offset = blobOffsets[match.blob] else { throw SubsetError.invalidArchive }
            if let last = entries.indices.last, entries[last].id + entries[last].run == match.id,
               entries[last].offset == offset {
                entries[last].run += 1
            } else {
                entries.append(Entry(id: match.id, run: 1, length: UInt64(match.blob.length), offset: offset))
            }
        }
        let directory = encode(entries)
        let root: Data
        let leaf: Data
        if directory.count <= 16_384 - headerLength {
            root = directory
            leaf = Data()
        } else {
            guard let first = entries.first else { throw SubsetError.invalidArchive }
            root = encode([Entry(id: first.id, run: 0, length: UInt64(directory.count), offset: 0)])
            leaf = directory
        }
        let header = header(rootLength: root.count, metadataLength: metadata.count, leafLength: leaf.count,
                            tileLength: totalBytes, addressed: matches.count, entryCount: entries.count,
                            uniqueCount: blobs.count, source: source, bounds: bounds, minZoom: minZoom)
        let directoryURL = output.deletingLastPathComponent()
        let outputSize = totalBytes + UInt64(header.count + root.count + leaf.count + metadata.count)
        let capacity = try? FileManager.default.attributesOfFileSystem(forPath: directoryURL.path)
        if let free = capacity?[.systemFreeSize] as? NSNumber, free.uint64Value < outputSize {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let staging = directoryURL.appending(path: ".\(UUID().uuidString).partial")
        guard FileManager.default.createFile(atPath: staging.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: staging) }
        let file = try FileHandle(forWritingTo: staging)
        defer { try? file.close() }
        for section in [header, root, metadata, leaf] {
            try file.write(contentsOf: section)
        }
        progress?(0.2)
        try await copy(blobs: blobs, from: archive, to: file, totalBytes: totalBytes, progress: progress)
        try file.synchronize()
        try file.close()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: staging, to: output)
        progress?(1)
    }

    private static func grids(bounds: RoutingPack.Bounds, minZoom: Int, maxZoom: Int) throws -> [Grid] {
        guard bounds.isValid, bounds.west < bounds.east, bounds.south >= -maximumLatitude,
              bounds.north <= maximumLatitude, degreesE7(bounds.west) < degreesE7(bounds.east),
              degreesE7(bounds.south) < degreesE7(bounds.north) else {
            throw SubsetError.invalidBounds
        }
        guard (0...30).contains(minZoom), (minZoom...30).contains(maxZoom) else {
            throw SubsetError.invalidArchive
        }
        func longitudeFraction(_ longitude: Double) -> Double { (longitude + 180) / 360 }
        func latitudeFraction(_ latitude: Double) -> Double {
            (1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2
        }
        func indices(from start: Double, to end: Double, side: Int) -> ClosedRange<Int> {
            let first = min(side - 1, max(0, Int(floor(start * Double(side)))))
            let last = min(side - 1, max(first, Int(ceil(end * Double(side))) - 1))
            return first...last
        }
        var grids: [Grid] = []
        var count = 0
        for zoom in minZoom...maxZoom {
            let side = 1 << zoom
            let grid = Grid(zoom: zoom,
                            columns: indices(from: longitudeFraction(bounds.west),
                                             to: longitudeFraction(bounds.east), side: side),
                            rows: indices(from: latitudeFraction(bounds.north),
                                          to: latitudeFraction(bounds.south), side: side))
            guard grid.count <= maximumCandidates - count else { throw SubsetError.tooManyTiles }
            count += grid.count
            grids.append(grid)
        }
        return grids
    }

    private static func metadata(from source: Source, bounds: RoutingPack.Bounds,
                                 minZoom: Int, maxZoom: Int) throws -> Data {
        guard var metadata = try JSONSerialization.jsonObject(with: source.metadata) as? [String: Any] else {
            throw SubsetError.invalidArchive
        }
        metadata["bounds"] = [bounds.west, bounds.south, bounds.east, bounds.north]
        metadata["center"] = [(bounds.west + bounds.east) / 2, (bounds.south + bounds.north) / 2, Double(maxZoom)]
        metadata["minzoom"] = minZoom
        metadata["maxzoom"] = maxZoom
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])
        guard data.count <= maximumRead else { throw SubsetError.invalidArchive }
        return data
    }

    // PMTiles v3 directories store varint columns, with delta-coded IDs.
    private static func encode(_ entries: [Entry]) -> Data {
        var data = Data()
        func append(_ value: UInt64) {
            var value = value
            while value >= 128 {
                data.append(UInt8(value & 127) | 128)
                value >>= 7
            }
            data.append(UInt8(value))
        }
        append(UInt64(entries.count))
        var lastID: UInt64 = 0
        for entry in entries {
            append(entry.id - lastID)
            lastID = entry.id
        }
        for entry in entries { append(entry.run) }
        for entry in entries { append(entry.length) }
        for entry in entries { append(entry.offset + 1) }
        return data
    }

    private static func header(rootLength: Int, metadataLength: Int, leafLength: Int, tileLength: UInt64,
                               addressed: Int, entryCount: Int, uniqueCount: Int, source: Source,
                               bounds: RoutingPack.Bounds, minZoom: Int) -> Data {
        let metadataOffset = headerLength + rootLength
        let leafOffset = metadataOffset + metadataLength
        var bytes = Data("PMTiles".utf8)
        bytes.append(3)
        func appendInteger<T: FixedWidthInteger>(_ number: T) {
            var number = number.littleEndian
            withUnsafeBytes(of: &number) { bytes.append(contentsOf: $0) }
        }
        for field in [UInt64(headerLength), UInt64(rootLength), UInt64(metadataOffset), UInt64(metadataLength),
                      UInt64(leafOffset), UInt64(leafLength), UInt64(leafOffset + leafLength), tileLength,
                      UInt64(addressed), UInt64(entryCount), UInt64(uniqueCount)] {
            appendInteger(field)
        }
        // Tile payloads follow source file order. Directories and metadata are uncompressed.
        bytes.append(contentsOf: [0, 1, source.tileCompression, 1, UInt8(minZoom), UInt8(source.maxZoom)])
        for coordinate in [bounds.west, bounds.south, bounds.east, bounds.north] {
            appendInteger(degreesE7(coordinate))
        }
        bytes.append(UInt8(source.maxZoom))
        appendInteger(degreesE7((bounds.west + bounds.east) / 2))
        appendInteger(degreesE7((bounds.south + bounds.north) / 2))
        return bytes
    }

    private static func degreesE7(_ degrees: Double) -> Int32 {
        Int32((degrees * 10_000_000).rounded())
    }

    private static func copy(blobs: [Blob], from archive: PMTileArchive, to file: FileHandle, totalBytes: UInt64,
                             progress: (@Sendable (Double) -> Void)?) async throws {
        var first = 0
        var copied: UInt64 = 0
        var lastPercent = 20
        while first < blobs.count {
            try Task.checkCancellation()
            let start = blobs[first].offset
            var end = start + UInt64(blobs[first].length)
            var next = first + 1
            // Nearby blobs share a bounded range request even if a few source bytes between them are omitted.
            while next < blobs.count {
                let blob = blobs[next]
                let blobEnd = blob.offset + UInt64(blob.length)
                guard blobEnd - start <= UInt64(maximumRead),
                      blob.offset <= end || blob.offset - end <= 4_096 else { break }
                end = max(end, blobEnd)
                next += 1
            }
            let bytes = try await archive.subsetBytes(offset: start, count: Int(end - start))
            try Task.checkCancellation()
            guard bytes.count == Int(end - start) else { throw SubsetError.invalidArchive }
            for blob in blobs[first..<next] {
                let offset = bytes.startIndex + Int(blob.offset - start)
                try file.write(contentsOf: bytes[offset..<(offset + blob.length)])
                copied += UInt64(blob.length)
            }
            let fraction = 0.2 + 0.79 * Double(copied) / Double(totalBytes)
            let percent = Int(fraction * 100)
            if percent > lastPercent {
                progress?(fraction)
                lastPercent = percent
            }
            first = next
        }
    }
}
