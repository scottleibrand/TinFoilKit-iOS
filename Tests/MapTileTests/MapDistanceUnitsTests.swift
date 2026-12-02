import Foundation
import XCTest
@testable import TinfoilKit

final class MapDistanceUnitsTests: XCTestCase {
    func testSystemUsesLocalRoadUnitsAndExplicitChoicesOverrideThem() {
        let us = Locale(identifier: "en_US")
        let uk = Locale(identifier: "en_GB")
        let france = Locale(identifier: "fr_FR")
        XCTAssertEqual(MapDistanceUnits.automatic.resolved(locale: us), .imperial)
        XCTAssertEqual(MapDistanceUnits.automatic.resolved(locale: uk), .imperial)
        XCTAssertEqual(MapDistanceUnits.automatic.resolved(locale: france), .metric)
        XCTAssertEqual(MapDistanceUnits.metric.resolved(locale: us), .metric)
        XCTAssertEqual(MapDistanceUnits.imperial.resolved(locale: france), .imperial)
    }

    func testDistanceLabelsChooseShortAndLongUnits() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(MapDistanceUnits.metric.format(100, locale: locale).split(whereSeparator: \.isWhitespace).last, "m")
        XCTAssertEqual(MapDistanceUnits.metric.format(1_200, locale: locale).split(whereSeparator: \.isWhitespace).last, "km")
        XCTAssertEqual(MapDistanceUnits.imperial.format(100, locale: locale).split(whereSeparator: \.isWhitespace).last, "ft")
        XCTAssertEqual(MapDistanceUnits.imperial.format(1_609.344, locale: locale).split(whereSeparator: \.isWhitespace).last, "mi")
    }
}
