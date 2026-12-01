import CoreLocation
import XCTest
@testable import TinfoilKit

final class DesktopMapAreaGeometryTests: XCTestCase {
    func testSelectionMustFitOneAdvertisedRectangle() throws {
        let center = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let candidate = try XCTUnwrap(DesktopMapAreaGeometry.box(around: center, side: .medium))
        let left = RoutingPack.Bounds(west: -1, south: -1, east: 0, north: 1)
        let right = RoutingPack.Bounds(west: 0, south: -1, east: 1, north: 1)
        let combined = RoutingPack.Bounds(west: -1, south: -1, east: 1, north: 1)

        XCTAssertFalse(DesktopMapAreaGeometry.isCovered(candidate, by: [left, right]))
        XCTAssertTrue(DesktopMapAreaGeometry.isCovered(candidate, by: [combined]))
    }

    func testGeometryRejectsDatelineCrossingAndPolarSelections() {
        let wrap = RoutingPack.Bounds(west: 170, south: -10, east: -170, north: 10)
        let polar = RoutingPack.Bounds(west: -10, south: 80, east: 10, north: 90)
        let clipped = DesktopMapAreaGeometry.detailAreas([wrap, polar])
        XCTAssertEqual(clipped.count, 1)
        XCTAssertEqual(clipped.first?.north, DesktopMapAreaGeometry.latitudeLimit)
        XCTAssertNil(DesktopMapAreaGeometry.box(around: .init(latitude: 0, longitude: 179.99), side: .large))
        XCTAssertNil(DesktopMapAreaGeometry.box(around: .init(latitude: 85, longitude: 0), side: .large))
        XCTAssertNil(DesktopMapAreaGeometry.box(around: .init(latitude: .nan, longitude: 0), side: .small))
    }

    func testInitialSelectionFallsBackToHomeAndUsesSmallerSizeWhenNeeded() {
        let detail = RoutingPack.Bounds(west: -122.45, south: 47.56, east: -122.34, north: 47.64)
        let lastMap = CLLocationCoordinate2D(latitude: 10, longitude: 10)
        let home = CLLocationCoordinate2D(latitude: 47.6, longitude: -122.395)
        let selected = DesktopMapAreaGeometry.initialSelection(in: [detail], seeds: [lastMap, home])

        XCTAssertEqual(selected.side, .small)
        XCTAssertEqual(selected.center.latitude, home.latitude)
        XCTAssertEqual(selected.center.longitude, home.longitude)
    }

    func testSizesUseKilometersAtTheSelectionCenter() throws {
        let center = CLLocationCoordinate2D(latitude: 60, longitude: 0)
        let box = try XCTUnwrap(DesktopMapAreaGeometry.box(around: center, side: .large))
        let horizontal = CLLocation(latitude: center.latitude, longitude: box.west)
            .distance(from: CLLocation(latitude: center.latitude, longitude: box.east))
        let vertical = CLLocation(latitude: box.south, longitude: center.longitude)
            .distance(from: CLLocation(latitude: box.north, longitude: center.longitude))
        XCTAssertEqual(horizontal / 1_000, 30, accuracy: 0.2)
        XCTAssertEqual(vertical / 1_000, 30, accuracy: 0.2)
    }

    func testInitialSelectionFitsNarrowAreas() {
        let detail = RoutingPack.Bounds(west: -0.01, south: -0.01, east: 0.01, north: 0.01)
        let selected = DesktopMapAreaGeometry.initialSelection(in: [detail], seeds: [])
        XCTAssertEqual(selected.side, .tiny)
        XCTAssertEqual(selected.center.latitude, 0)
        XCTAssertEqual(selected.center.longitude, 0)
    }
}
