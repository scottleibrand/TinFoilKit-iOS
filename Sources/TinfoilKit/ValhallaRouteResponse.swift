import CoreLocation
import Foundation

enum ValhallaRouteResponse {
    static func decode(_ data: Data) throws -> MapRoute {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let trip = response.trip else { throw RouteError.noRoute }
        let metersPerUnit: Double
        switch trip.units?.lowercased() {
        case nil, "kilometers", "kilometres", "km": metersPerUnit = 1_000
        case "miles", "mi": metersPerUnit = 1_609.344
        default: throw RouteError.invalidResponse
        }
        let totalMeters = trip.summary.length * metersPerUnit
        guard trip.status == 0, !trip.legs.isEmpty, totalMeters.isFinite, totalMeters >= 0,
              trip.summary.time.isFinite, trip.summary.time >= 0 else { throw RouteError.invalidResponse }
        var points: [MapRoute.Point] = []
        var steps: [MapRoute.Step] = []
        var roadSections: [MapRoute.RoadSection] = []
        for leg in trip.legs {
            let line = try decodePolyline(leg.shape)
            guard line.count >= 2 else { throw RouteError.invalidResponse }
            for (index, maneuver) in leg.maneuvers.enumerated() {
                let meters = maneuver.length * metersPerUnit
                let start = maneuver.beginShapeIndex
                guard line.indices.contains(start),
                      meters.isFinite, meters >= 0 else { throw RouteError.invalidResponse }
                steps.append(MapRoute.Step(id: steps.count, instruction: maneuver.instruction,
                                           start: line[start], meters: meters))
                let endLimit = leg.maneuvers.dropFirst(index + 1).first?.beginShapeIndex ?? line.count - 1
                if let end = maneuver.endShapeIndex, line.indices.contains(end), end > start, end <= endLimit,
                   !maneuver.roadNames.isEmpty {
                    roadSections.append(.init(pointIndices: (points.count + start)...(points.count + end),
                                              names: maneuver.roadNames))
                }
            }
            points += line
        }
        return MapRoute(points: points, steps: steps, meters: totalMeters, seconds: trip.summary.time,
                        languageCode: trip.language, roadSections: roadSections)
    }

    static func decodePolyline(_ shape: String) throws -> [MapRoute.Point] {
        var bytes = shape.utf8.makeIterator()
        var latitude = 0
        var longitude = 0
        var points: [MapRoute.Point] = []
        while let first = bytes.next() {
            latitude += try component(first, from: &bytes)
            guard let next = bytes.next() else { throw RouteError.invalidResponse }
            longitude += try component(next, from: &bytes)
            let point = MapRoute.Point(latitude: Double(latitude) / 1_000_000,
                                       longitude: Double(longitude) / 1_000_000)
            guard CLLocationCoordinate2DIsValid(point.coordinate) else { throw RouteError.invalidResponse }
            points.append(point)
        }
        return points
    }

    private static func component(_ first: UInt8, from iterator: inout String.UTF8View.Iterator) throws -> Int {
        var byte = first
        var value = 0
        for shift in stride(from: 0, through: 30, by: 5) {
            guard (63...126).contains(byte) else { break }
            let part = Int(byte - 63)
            value |= (part & 31) << shift
            if part & 32 == 0 {
                return value & 1 == 0 ? value >> 1 : ~(value >> 1)
            }
            guard let next = iterator.next() else { break }
            byte = next
        }
        throw RouteError.invalidResponse
    }

    private struct Response: Decodable {
        struct Trip: Decodable {
            struct Summary: Decodable { let length: Double; let time: Double }
            struct Leg: Decodable {
                struct Maneuver: Decodable {
                    let instruction: String
                    let beginShapeIndex: Int
                    let endShapeIndex: Int?
                    let length: Double
                    let roadNames: [String]

                    private enum CodingKeys: String, CodingKey {
                        case instruction, length, type
                        case beginShapeIndex = "begin_shape_index"
                        case endShapeIndex = "end_shape_index"
                        case streetNames = "street_names"
                    }

                    init(from decoder: Decoder) throws {
                        let values = try decoder.container(keyedBy: CodingKeys.self)
                        instruction = try values.decode(String.self, forKey: .instruction)
                        beginShapeIndex = try values.decode(Int.self, forKey: .beginShapeIndex)
                        length = try values.decode(Double.self, forKey: .length)
                        endShapeIndex = try? values.decode(Int.self, forKey: .endShapeIndex)
                        // Valhalla's street_names apply to the maneuver. Begin names and exit signs
                        // can describe an intersecting road. Use only ordinary road maneuvers.
                        switch (try? values.decode(Int.self, forKey: .type)) ?? 0 {
                        case 1...3, 7...11, 14...16:
                            let names = (try? values.decode([String].self, forKey: .streetNames)) ?? []
                            roadNames = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                        default:
                            roadNames = []
                        }
                    }
                }

                let shape: String
                let maneuvers: [Maneuver]
            }

            let status: Int
            let units: String?
            let language: String?
            let summary: Summary
            let legs: [Leg]
        }

        let trip: Trip?
    }
}
