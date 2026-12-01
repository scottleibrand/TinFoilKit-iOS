import XCTest
@testable import TinfoilKit

final class PMTileSubsetTests: XCTestCase {
    func testCopiesDetailAndAncestorWithOriginalCompressedBytesAndAttribution() async throws {
        let coarseTile = MapTile(zoom: 0, x: 0, y: 0)
        let detailTile = MapTile(zoom: 2, x: 1, y: 1)
        let otherTile = MapTile(zoom: 2, x: 2, y: 1)
        // The source stores excluded payload bytes between the two selected blobs.
        let coarseBytes = Data([31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 147, 98, 0, 0, 36, 232, 244, 241, 2, 0, 0, 0])
        let detailBytes = Data([31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 147, 98, 210, 96, 4, 0, 181, 34, 62, 55, 4, 0, 0, 0])
        let excludedBytes = Data([31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 147, 98, 210, 96, 2, 0, 15, 115, 55, 174, 4, 0, 0, 0])
        let source = makeArchive(tiles: [(coarseTile, coarseBytes), (otherTile, excludedBytes), (detailTile, detailBytes)],
                                 minZoom: 0, maxZoom: 2, tileCompression: 2)
        let output = tempOutput()
        defer { try? FileManager.default.removeItem(at: output) }
        let bounds = RoutingPack.Bounds(west: -15, south: 5, east: -5, north: 15)

        try await PMTileSubset.write(from: reader(of: source), bounds: bounds, to: output)

        let subset = PMTileArchive(url: output)
        let coarse = try await subset.vectorTile(coarseTile)
        let detail = try await subset.vectorTile(detailTile)
        let other = try await subset.vectorTile(otherTile)
        XCTAssertEqual(coarse, Data([26, 0]))
        XCTAssertEqual(detail, Data([26, 2, 40, 1]))
        XCTAssertNil(other)
        let file = try Data(contentsOf: output)
        let payloadOffset = Int(readUInt64(file, at: 56))
        XCTAssertEqual(Data(file[payloadOffset...]), coarseBytes + detailBytes)
        XCTAssertEqual(file[98], 2)
        XCTAssertEqual(readUInt64(file, at: 72), 2)
        XCTAssertEqual(file.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: 102, as: Int32.self)) },
                       -150_000_000)

        let description = try await subset.subsetDescription()
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: description.metadata) as? [String: Any])
        XCTAssertEqual(metadata["bounds"] as? [Double], [-15, 5, -5, 15])
        XCTAssertEqual(metadata["minzoom"] as? Int, 0)
        XCTAssertEqual(metadata["maxzoom"] as? Int, 2)
        XCTAssertEqual(metadata["attribution"] as? String, "fixture")
        XCTAssertEqual((metadata["vector_layers"] as? [[String: String]])?.first?["id"], "roads")
    }

    func testMissingDetailAndOversizeAreaAreRejectedWithoutPublishingFile() async throws {
        let worldTile = MapTile(zoom: 0, x: 0, y: 0)
        let detailTile = MapTile(zoom: 2, x: 2, y: 1)
        let source = makeArchive(tiles: [(worldTile, Data([1])), (detailTile, Data([2]))], minZoom: 0, maxZoom: 2)
        let output = tempOutput()
        let bounds = RoutingPack.Bounds(west: -15, south: 5, east: -5, north: 15)
        do {
            try await PMTileSubset.write(from: reader(of: source), bounds: bounds, to: output)
            XCTFail("An ancestor tile alone does not provide street-level coverage")
        } catch PMTileSubset.SubsetError.noDetail {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))

        let large = RoutingPack.Bounds(west: -180, south: -85, east: 180, north: 85)
        XCTAssertThrowsError(try PMTileSubset.candidateTileCount(bounds: large, minZoom: 0, maxZoom: 16)) { error in
            guard case PMTileSubset.SubsetError.tooManyTiles = error else { return XCTFail("\(error)") }
        }
    }

    func testLargerDirectoryHasReadableLeafWithinRootLimit() async throws {
        let zoom = 7
        // A rectangle with 4,096 distinct blobs is large enough to require a leaf.
        let tiles = (32..<96).flatMap { x in
            (32..<96).map { y in (MapTile(zoom: zoom, x: x, y: y), Data([UInt8(x), UInt8(y)])) }
        }
        let source = makeArchive(tiles: tiles, minZoom: zoom, maxZoom: zoom)
        let output = tempOutput()
        defer { try? FileManager.default.removeItem(at: output) }
        let bounds = RoutingPack.Bounds(west: -89.9, south: -66.4, east: 89.9, north: 66.4)

        try await PMTileSubset.write(from: reader(of: source), bounds: bounds, to: output)

        let outputData = try Data(contentsOf: output)
        XCTAssertLessThanOrEqual(readUInt64(outputData, at: 8) + readUInt64(outputData, at: 16), 16_384)
        XCTAssertGreaterThan(readUInt64(outputData, at: 48), 0)
        XCTAssertEqual(readUInt64(outputData, at: 72), 4_096)
        let subset = PMTileArchive(url: output)
        let first = try await subset.vectorTile(tiles[0].0)
        let last = try await subset.vectorTile(tiles[4_095].0)
        XCTAssertEqual(first, tiles[0].1)
        XCTAssertEqual(last, tiles[4_095].1)
    }

    func testCanceledPayloadReadRemovesPartialFile() async throws {
        let detail = MapTile(zoom: 2, x: 1, y: 1)
        let source = makeArchive(tiles: [(detail, Data([1]))], minZoom: 2, maxZoom: 2)
        let payloadOffset = readUInt64(source, at: 56)
        let archive = PMTileArchive { offset, count in
            if offset >= payloadOffset { throw CancellationError() }
            return source.subdata(in: Int(offset)..<(Int(offset) + count))
        }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "Region.pmtiles")
        let bounds = RoutingPack.Bounds(west: -15, south: 5, east: -5, north: 15)

        do {
            try await PMTileSubset.write(from: archive, bounds: bounds, to: output)
            XCTFail("A canceled copy should fail")
        } catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    private func tempOutput() -> URL {
        URL.temporaryDirectory.appending(path: "\(UUID().uuidString).pmtiles")
    }

    private func reader(of source: Data) -> PMTileArchive {
        PMTileArchive { offset, count in
            guard offset <= UInt64(source.count), UInt64(count) <= UInt64(source.count) - offset else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return source.subdata(in: Int(offset)..<(Int(offset) + count))
        }
    }

    private func makeArchive(tiles: [(MapTile, Data)], minZoom: Int, maxZoom: Int, tileCompression: UInt8 = 1) -> Data {
        var tileData = Data()
        let indexes = tiles.map { tile, payload in
            let address = UInt64(tileData.count) + 1
            tileData.append(payload)
            return (id: tile.id, length: UInt64(payload.count), address: address)
        }.sorted { $0.id < $1.id }
        var previousID: UInt64 = 0
        let ids = indexes.map { entry in
            defer { previousID = entry.id }
            return entry.id - previousID
        }
        var directory = varints([UInt64(indexes.count)] + ids)
        directory.append(Data(repeating: 1, count: indexes.count))
        directory.append(varints(indexes.map(\.length)))
        directory.append(varints(indexes.map(\.address)))

        let leaf = directory.count > 16_257 ? directory : Data()
        let root = leaf.isEmpty ? directory : varints([1, indexes[0].id, 0, UInt64(leaf.count), 1])
        let metadata = Data(#"{"vector_layers":[{"id":"roads"}],"attribution":"fixture"}"#.utf8)
        let metadataOffset = 127 + root.count
        let leafOffset = metadataOffset + metadata.count
        var header = Data(repeating: 0, count: 127)
        header.replaceSubrange(0..<8, with: Array("PMTiles".utf8) + [3])
        let sizes = [127, root.count, metadataOffset, metadata.count,
                     leafOffset, leaf.count, leafOffset + leaf.count, tileData.count]
        for (index, size) in sizes.enumerated() {
            var value = UInt64(size).littleEndian
            let offset = 8 + index * 8
            withUnsafeBytes(of: &value) { header.replaceSubrange(offset..<(offset + 8), with: $0) }
        }
        header.replaceSubrange(97...101, with: [1, tileCompression, 1, UInt8(minZoom), UInt8(maxZoom)])
        return header + root + metadata + leaf + tileData
    }

    private func varints(_ values: [UInt64]) -> Data {
        var result = Data()
        for value in values {
            var value = value
            while value > 127 {
                result.append(128 + UInt8(value % 128))
                value /= 128
            }
            result.append(UInt8(value))
        }
        return result
    }

    private func readUInt64(_ bytes: Data, at offset: Int) -> UInt64 {
        bytes.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    }
}
