import Foundation
import XCTest
@testable import TinfoilKit

final class WSDOTClosureSnapshotTests: XCTestCase {
    private let checkedAt = Date(timeIntervalSince1970: 1_800_000_000)

    func testEndpointUsesOfficialClosureLayerAndFixedBounds() throws {
        let endpoint = WSDOTClosureSnapshot.endpoint
        XCTAssertEqual(endpoint.scheme, "https")
        XCTAssertEqual(endpoint.host, "data.wsdot.wa.gov")
        XCTAssertTrue(endpoint.path.hasSuffix("/FeatureServer/2/query"))
        let query = try XCTUnwrap(URLComponents(url: endpoint, resolvingAgainstBaseURL: false)?.queryItems)
        let parameters = Dictionary(uniqueKeysWithValues: query.compactMap { item in
            item.value.map { (item.name, $0) }
        })
        XCTAssertEqual(parameters["geometry"], "-123.2,46.9,-121.2,48.25")
        XCTAssertEqual(parameters["where"], "RoadClosedFlag=1")
        XCTAssertEqual(parameters["outSR"], "4326")
        XCTAssertTrue(parameters["outFields"]?.contains("RoadClosedFlag") == true)
    }

    func testDecodesLineAndMultilineAndKeepsSourceTimestamp() throws {
        let snapshot = try decode([
            feature(id: 9),
            feature(id: 10, kind: "MultiLineString",
                    coordinates: [[[-122.25, 47.62], [-122.24, 47.62]], [[-122.23, 47.63], [-122.22, 47.64]]]),
            feature(id: 11, closed: 0)
        ])
        XCTAssertEqual(snapshot.closures.map(\.id), [9, 10])
        XCTAssertEqual(snapshot.closures[0].lines[0][0], point(47.6, -122.34))
        XCTAssertEqual(snapshot.closures[1].lines.count, 2)
        XCTAssertEqual(snapshot.closures[0].updatedAt, Date(timeIntervalSince1970: 1_794_267_630.627))
        XCTAssertEqual(snapshot.closures[0].road, "SR 116")
        XCTAssertEqual(snapshot.closures[0].direction, "Both Directions")
        let cached = try JSONDecoder().decode(WSDOTClosureSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(cached, snapshot)
        let date = checkedAt.addingTimeInterval(60)
        let revalidated = cached.revalidated(at: date, etag: nil, lastModified: "new")
        XCTAssertEqual(revalidated.checkedAt, date)
        XCTAssertEqual(revalidated.etag, "\"sample\"")
        XCTAssertEqual(revalidated.lastModified, "new")
        XCTAssertEqual(revalidated.closures, snapshot.closures)
    }

    func testEmptyIsCompleteOnlyWithoutTruncationOrServiceError() throws {
        XCTAssertTrue(try decode([]).closures.isEmpty)
        for fields in [
            ["exceededTransferLimit": true],
            ["properties": ["exceededTransferLimit": true]]
        ] as [[String: Any]] {
            XCTAssertThrowsError(try decode([], fields: fields)) {
                XCTAssertEqual($0 as? WSDOTClosureSnapshot.FeedError, .incomplete)
            }
        }
        let serviceError = Data(#"{"error":{"code":500,"message":"Unavailable"}}"#.utf8)
        XCTAssertThrowsError(try WSDOTClosureSnapshot.decode(serviceError, checkedAt: checkedAt,
                                                             etag: nil, lastModified: nil)) {
            XCTAssertEqual($0 as? WSDOTClosureSnapshot.FeedError, .invalidResponse)
        }
        XCTAssertThrowsError(try decode([], fields: ["error": ["code": 500]])) {
            XCTAssertEqual($0 as? WSDOTClosureSnapshot.FeedError, .invalidResponse)
        }
        XCTAssertThrowsError(try decode((1...2_000).map { feature(id: $0) })) {
            XCTAssertEqual($0 as? WSDOTClosureSnapshot.FeedError, .incomplete)
        }
    }

    func testRejectsWrongGeometryDuplicateIDsAndOversizedPayload() throws {
        for features in [
            [feature(id: 1, coordinates: [[-122.33, 47.6]])],
            [feature(id: 1, coordinates: [[-122.33, 47.6], [200, 47.6]])],
            [feature(id: 1, kind: "Point", coordinates: [-122.33, 47.6])],
            [feature(id: 1), feature(id: 1)]
        ] {
            XCTAssertThrowsError(try decode(features)) {
                XCTAssertEqual($0 as? WSDOTClosureSnapshot.FeedError, .invalidResponse)
            }
        }
        let oversized = Data(repeating: 32, count: WSDOTClosureSnapshot.maximumResponseBytes + 1)
        XCTAssertThrowsError(try WSDOTClosureSnapshot.decode(oversized, checkedAt: checkedAt, etag: nil,
                                                             lastModified: nil)) {
            XCTAssertEqual($0 as? WSDOTClosureSnapshot.FeedError, .responseTooLarge)
        }
    }

    func testAdvisoriesMatchCrossingsNearbyParallelAndEndpointProximity() throws {
        let snapshot = try decode([feature(id: 1)])
        let routes = [
            [point(47.59, -122.32), point(47.61, -122.32)],
            [point(47.60015, -122.33), point(47.60015, -122.31)],
            [point(47.6001, -122.29965), point(47.6001, -122.29)],
            [point(47.2, -122.32), point(48, -122.32)]
        ]
        for points in routes {
            let advisories = try XCTUnwrap(snapshot.advisories(for: route(points), mode: .driving))
            XCTAssertEqual(advisories.nearby.map(\.id), [1])
            XCTAssertTrue(advisories.onRoadAndDirection.isEmpty)
        }
        for points in [[point(47.6005, -122.33), point(47.6005, -122.31)],
                       [point(47.59, -122.29), point(47.61, -122.29)]] {
            XCTAssertEqual(snapshot.advisories(for: route(points), mode: .driving)?.count, 0)
        }
        XCTAssertNil(snapshot.advisories(for: route([point(47.6, -122.33)]), mode: .driving))
        XCTAssertNil(snapshot.advisories(for: route([point(35, -110), point(36, -111)]), mode: .driving))
        let coarseRoute = (0..<258).map { point($0.isMultiple(of: 2) ? 47.2 : 48, -122.32) }
        XCTAssertNil(snapshot.advisories(for: route(coarseRoute), mode: .driving))
    }

    func testRoadAndDirectionMatchesRequireAlignedOverlapOnTheSameHighway() throws {
        let snapshot = try decode([
            feature(id: 1, direction: "Eastbound", coordinates: [[-122.30, 47.6], [-122.34, 47.6]]),
            feature(id: 2, direction: "Westbound"),
            feature(id: 3),
            feature(id: 4, direction: "Unknown"),
            feature(id: 5, road: "US 116"),
            feature(id: 6, coordinates: [[-122.32, 47.59], [-122.32, 47.61]]),
            feature(id: 7, coordinates: [[-122.34, 47.60025], [-122.30, 47.60025]]),
            feature(id: 8, coordinates: [[-122.30, 47.6], [-122.29, 47.6]])
        ])
        let eastbound = route([point(47.6, -122.33), point(47.6, -122.30)], names: ["WA-116", "Road name"])
        let east = try XCTUnwrap(snapshot.advisories(for: eastbound, mode: .driving))
        XCTAssertEqual(east.onRoadAndDirection.map(\.id), [1, 3])
        XCTAssertEqual(east.nearby.map(\.id), [2, 4, 5, 6, 7, 8])
        let westbound = route([point(47.6, -122.30), point(47.6, -122.33)], names: ["State Route 116"])
        let west = try XCTUnwrap(snapshot.advisories(for: westbound, mode: .driving))
        XCTAssertEqual(west.onRoadAndDirection.map(\.id), [2, 3])
        let walking = try XCTUnwrap(snapshot.advisories(for: eastbound, mode: .walking))
        XCTAssertTrue(walking.onRoadAndDirection.isEmpty)
        XCTAssertEqual(walking.nearby.count, 8)
    }

    func testRoadNameAppliesOnlyToItsOwnRouteSection() throws {
        let snapshot = try decode([
            feature(id: 1, coordinates: [[-122.339, 47.6], [-122.335, 47.6]]),
            feature(id: 2, coordinates: [[-122.325, 47.6], [-122.32, 47.6]])
        ])
        let points = [point(47.6, -122.34), point(47.6, -122.33), point(47.6, -122.30)]
        let drive = MapRoute(
            points: points.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
            steps: [], meters: 3_000, seconds: nil, roadSections: [.init(pointIndices: 0...1, names: ["SR 116"])]
        )
        let advisories = try XCTUnwrap(snapshot.advisories(for: drive, mode: .driving))
        XCTAssertEqual(advisories.onRoadAndDirection.map(\.id), [1])
        XCTAssertEqual(advisories.nearby.map(\.id), [2])
    }

    func testSignedHighwayDirectionTakesPrecedenceOnACurve() throws {
        let snapshot = try decode([
            feature(id: 1, road: "I-5", direction: "Northbound"),
            feature(id: 2, road: "Interstate 5", direction: "Eastbound")
        ])
        let points = [point(47.6, -122.34), point(47.6, -122.31)]
        let northbound = try XCTUnwrap(snapshot.advisories(for: route(points, names: ["I 5 North"]), mode: .driving))
        XCTAssertEqual(northbound.onRoadAndDirection.map(\.id), [1])
        XCTAssertEqual(northbound.nearby.map(\.id), [2])
        let ambiguous = route(points, names: ["I 5 North", "I 5 South"])
        XCTAssertTrue(try XCTUnwrap(snapshot.advisories(for: ambiguous, mode: .driving)).onRoadAndDirection.isEmpty)
    }

    func testSeattleGraphReturnsSignedHighwayDirectionForAdvisories() throws {
        guard let pack = Bundle.main.url(forResource: "Seattle", withExtension: "tfkroute",
                                         subdirectory: "routing-packs") else {
            throw XCTSkip("Bundle the Seattle routing pack to verify the publisher graph.")
        }
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try RegionalRouteStore.stagePack(pack, at: directory) { _ in }
        let engine = try RouteEngine(folder: directory)
        let drive = try engine.route(from: .init(latitude: 47.5735, longitude: -122.319),
                                     to: .init(latitude: 47.6167, longitude: -122.329),
                                     mode: .driving, units: .metric)
        let section = try XCTUnwrap(drive.roadSections.first { $0.names.contains("I 5 North") })
        let points = drive.points[section.pointIndices].prefix { $0.latitude < 47.595 }
        let segment = try XCTUnwrap(zip(points, points.dropFirst()).max {
            abs($0.1.latitude - $0.0.latitude) < abs($1.1.latitude - $1.0.latitude)
        })
        let coordinates = [[segment.0.longitude, segment.0.latitude], [segment.1.longitude, segment.1.latitude]]
        let snapshot = try decode([
            feature(id: 1, road: "I-5", direction: "Northbound", coordinates: coordinates),
            feature(id: 2, road: "I-5", direction: "Southbound", coordinates: coordinates)
        ])
        let advisories = try XCTUnwrap(snapshot.advisories(for: drive, mode: .driving))
        XCTAssertEqual(advisories.onRoadAndDirection.map(\.id), [1])
        XCTAssertEqual(advisories.nearby.map(\.id), [2])
    }

    private func route(_ points: [WSDOTCoordinate], names: [String] = []) -> MapRoute {
        MapRoute(points: points.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
                 steps: [], meters: 0, seconds: nil,
                 roadSections: names.isEmpty ? [] : [.init(pointIndices: 0...(points.count - 1), names: names)])
    }

    private func point(_ latitude: Double, _ longitude: Double) -> WSDOTCoordinate {
        .init(latitude: latitude, longitude: longitude)
    }

    private func feature(id: Int, closed: Int = 1, kind: String = "LineString", road: String = "SR 116",
                         direction: String = "Both Directions",
                         coordinates: Any = [[-122.34, 47.6], [-122.30, 47.6]]) -> [String: Any] {
        [
            "type": "Feature",
            "properties": [
                "OBJECTID": id, "Road": road, "RoadDirection": direction,
                "HeadlineMessage": "Reported road closure", "LastModifiedDate": 1_794_267_630_627,
                "RoadClosedFlag": closed
            ],
            "geometry": ["type": kind, "coordinates": coordinates]
        ]
    }

    private func decode(_ features: [[String: Any]], fields: [String: Any] = [:]) throws -> WSDOTClosureSnapshot {
        var collection = fields
        collection["type"] = "FeatureCollection"
        collection["features"] = features
        return try WSDOTClosureSnapshot.decode(JSONSerialization.data(withJSONObject: collection),
                                               checkedAt: checkedAt, etag: "\"sample\"", lastModified: nil)
    }
}
