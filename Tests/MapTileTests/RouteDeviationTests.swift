import CoreLocation
import XCTest
@testable import TinfoilKit

final class RouteDeviationTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let eastbound = [
        MapRoute.Point(latitude: 0, longitude: 0),
        MapRoute.Point(latitude: 0, longitude: 0.01)
    ]

    func testNeedsThreeDistinctFarFixesSpanningSixSeconds() {
        var deviation = RouteDeviation(points: eastbound, mode: .walking)
        let first = fix(latitude: 0.001, at: 0)
        XCTAssertFalse(deviation.update(first, now: start))
        XCTAssertFalse(deviation.update(first, now: start.addingTimeInterval(1)))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 1))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 2))
        XCTAssertTrue(observe(&deviation, latitude: 0.001, at: 6))
    }

    func testUsesAccuracyBoundAndRequiresConfidentRecovery() {
        var deviation = RouteDeviation(points: eastbound, mode: .walking)
        XCTAssertFalse(observe(&deviation, latitude: 0.00045, accuracy: 15, at: 0))
        XCTAssertFalse(observe(&deviation, latitude: 0.00045, accuracy: 15, at: 3))
        XCTAssertFalse(observe(&deviation, latitude: 0.00045, accuracy: 15, at: 6))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 9))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 12))
        XCTAssertTrue(observe(&deviation, latitude: 0.001, at: 15))
        XCTAssertTrue(observe(&deviation, latitude: 0.00030, accuracy: 15, at: 18))
        XCTAssertFalse(observe(&deviation, latitude: 0, at: 21))
    }

    func testDrivingAllowsMoreLateralUncertaintyThanWalking() {
        var walking = RouteDeviation(points: eastbound, mode: .walking)
        var driving = RouteDeviation(points: eastbound, mode: .driving)
        for time in [0.0, 3.0] {
            XCTAssertFalse(observe(&walking, latitude: 0.0005, at: time))
            XCTAssertFalse(observe(&driving, latitude: 0.0005, at: time))
        }
        XCTAssertTrue(observe(&walking, latitude: 0.0005, at: 6))
        XCTAssertFalse(observe(&driving, latitude: 0.0005, at: 6))
    }

    func testStaleOutOfOrderAndInaccurateFixesDoNotCount() {
        var deviation = RouteDeviation(points: eastbound, mode: .walking)
        XCTAssertFalse(deviation.update(fix(latitude: 0.001, at: -16), now: start))
        XCTAssertFalse(deviation.update(fix(latitude: 0.001, at: 20), now: start))
        XCTAssertNil(deviation.latestAcceptedFix)
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 1))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, accuracy: 80, at: 3))
        XCTAssertFalse(deviation.update(fix(latitude: 0.001, at: 0), now: start.addingTimeInterval(5)))
        XCTAssertEqual(deviation.latestAcceptedFix?.timestamp, start.addingTimeInterval(1))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 7))
        XCTAssertTrue(observe(&deviation, latitude: 0.001, at: 8))
        XCTAssertTrue(observe(&deviation, latitude: 0, accuracy: -1, at: 9))
        XCTAssertFalse(observe(&deviation, latitude: 0, at: 10))
    }

    func testObservationGapStartsNewEvidenceWindow() {
        var deviation = RouteDeviation(points: eastbound, mode: .walking)
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 0))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 3))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 24))
        XCTAssertFalse(observe(&deviation, latitude: 0.001, at: 27))
        XCTAssertTrue(observe(&deviation, latitude: 0.001, at: 30))
    }

    func testUsesSegmentInteriorAndDoesNotExtendPastTheEndpoint() {
        var deviation = RouteDeviation(points: eastbound, mode: .walking)
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: 0.011, at: 0))
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: 0.011, at: 3))
        XCTAssertTrue(observe(&deviation, latitude: 0, longitude: 0.011, at: 6))
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: 0.005, at: 9))
    }

    func testDateLineSegmentUsesTheShortArc() {
        let route = [
            MapRoute.Point(latitude: 0, longitude: 179.99),
            MapRoute.Point(latitude: 0, longitude: -179.99)
        ]
        var deviation = RouteDeviation(points: route, mode: .walking)
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: 0, at: 0))
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: 0, at: 3))
        XCTAssertTrue(observe(&deviation, latitude: 0, longitude: 0, at: 6))
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: 180, at: 9))
        XCTAssertFalse(observe(&deviation, latitude: 0, longitude: -180, at: 12))
    }

    func testInvalidRouteOrFixDoesNotProduceAWarning() {
        let invalidRoute = [eastbound[0], .init(latitude: 91, longitude: 0)]
        for points in [[], [eastbound[0]], invalidRoute] {
            var deviation = RouteDeviation(points: points, mode: .walking)
            for time in [0.0, 3.0, 6.0] {
                XCTAssertFalse(observe(&deviation, latitude: 0.001, at: time))
            }
        }
        var deviation = RouteDeviation(points: eastbound, mode: .walking)
        for time in [0.0, 3.0, 6.0] {
            XCTAssertFalse(observe(&deviation, latitude: 91, at: time))
        }
    }

    private func observe(
        _ deviation: inout RouteDeviation, latitude: Double, longitude: Double = 0.005,
        accuracy: CLLocationAccuracy = 5, at offset: TimeInterval
    ) -> Bool {
        deviation.update(fix(latitude: latitude, longitude: longitude, accuracy: accuracy, at: offset),
                         now: start.addingTimeInterval(offset))
    }

    private func fix(
        latitude: Double, longitude: Double = 0.005,
        accuracy: CLLocationAccuracy = 5, at offset: TimeInterval
    ) -> CLLocation {
        CLLocation(coordinate: .init(latitude: latitude, longitude: longitude), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: start.addingTimeInterval(offset))
    }
}
