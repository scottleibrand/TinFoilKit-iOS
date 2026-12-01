import CoreLocation
import Foundation
import simd

/// Confirms that successive location fixes lie beyond the route and their reported uncertainty.
struct RouteDeviation {
    private static let earthRadius = 6_371_008.8
    private static let maximumFixAge: TimeInterval = 15
    private let segments: [Segment]
    private let clearance: CLLocationDistance
    private let maximumAccuracy: CLLocationAccuracy
    private(set) var latestAcceptedFix: CLLocation?
    private var firstDistantFixAt: Date?
    private var distantFixCount = 0
    private var isOffRoute = false

    init(points: [MapRoute.Point], mode: MapTravelMode) {
        clearance = mode == .walking ? 40 : 65
        maximumAccuracy = mode == .walking ? 35 : 60
        if points.count >= 2, points.allSatisfy({ CLLocationCoordinate2DIsValid($0.coordinate) }) {
            let vertices = points.map { Self.unitVector($0.coordinate) }
            segments = zip(vertices, vertices.dropFirst()).map { Segment(start: $0, end: $1) }
        } else {
            segments = []
        }
    }

    mutating func update(_ fix: CLLocation) -> Bool {
        update(fix, now: .now)
    }

    mutating func update(_ fix: CLLocation, now: Date) -> Bool {
        let age = now.timeIntervalSince(fix.timestamp)
        let accuracy = fix.horizontalAccuracy
        guard !segments.isEmpty, CLLocationCoordinate2DIsValid(fix.coordinate),
              accuracy.isFinite, (0...maximumAccuracy).contains(accuracy),
              (-2...Self.maximumFixAge).contains(age) else { return isOffRoute }
        if let lastFixAt = latestAcceptedFix?.timestamp {
            guard fix.timestamp > lastFixAt else { return isOffRoute }
            if fix.timestamp.timeIntervalSince(lastFixAt) > Self.maximumFixAge { clearEvidence() }
        }
        latestAcceptedFix = fix

        let point = Self.unitVector(fix.coordinate)
        let nearLimit = Self.squaredChord(meters: clearance - accuracy)
        var closest = Double.infinity
        for segment in segments {
            closest = min(closest, segment.squaredDistance(to: point))
            if closest <= nearLimit {
                isOffRoute = false
                clearEvidence()
                return false
            }
        }

        guard !isOffRoute else { return true }
        let farLimit = Self.squaredChord(meters: clearance + accuracy)
        guard closest > farLimit else {
            clearEvidence()
            return false
        }
        let first = firstDistantFixAt ?? fix.timestamp
        firstDistantFixAt = first
        distantFixCount += 1
        if distantFixCount >= 3, fix.timestamp.timeIntervalSince(first) >= 6 {
            isOffRoute = true
            clearEvidence()
        }
        return isOffRoute
    }

    private mutating func clearEvidence() {
        firstDistantFixAt = nil
        distantFixCount = 0
    }

    private static func squaredChord(meters: CLLocationDistance) -> Double {
        let chord = 2 * sin(meters / (2 * earthRadius))
        return chord * chord
    }

    private static func unitVector(_ coordinate: CLLocationCoordinate2D) -> SIMD3<Double> {
        let latitude = coordinate.latitude * .pi / 180
        let longitude = coordinate.longitude * .pi / 180
        return .init(cos(latitude) * cos(longitude), cos(latitude) * sin(longitude), sin(latitude))
    }

    private struct Segment {
        let start: SIMD3<Double>
        let end: SIMD3<Double>
        let normal: SIMD3<Double>?

        init(start: SIMD3<Double>, end: SIMD3<Double>) {
            self.start = start
            self.end = end
            let cross = simd_cross(start, end)
            let length = simd_length(cross)
            normal = length > 1e-12 ? cross / length : nil
        }

        func squaredDistance(to point: SIMD3<Double>) -> Double {
            // Project onto the plane of the great circle, then check the shorter arc between the endpoints.
            // Unit vectors keep this continuous at the antimeridian and near the poles.
            if let normal {
                let projected = point - simd_dot(point, normal) * normal
                let length = simd_length(projected)
                if length > 1e-12 {
                    let candidate = projected / length
                    if simd_dot(simd_cross(start, candidate), normal) >= 0,
                       simd_dot(simd_cross(candidate, end), normal) >= 0 {
                        return simd_distance_squared(point, candidate)
                    }
                }
            }
            return min(simd_distance_squared(point, start), simd_distance_squared(point, end))
        }
    }
}
