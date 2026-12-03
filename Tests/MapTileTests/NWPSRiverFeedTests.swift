import XCTest
@testable import TinfoilKit

final class NWPSRiverFeedTests: XCTestCase {
    private let gauge = NWPSRiverFeed.Gauge(id: "SQUW1", name: "Snoqualmie River at Snoqualmie Falls",
                                          latitude: 47.54, longitude: -121.84)

    func testGaugeSearchRoundsHomeAndUsesBoundedNOAAEndpoint() throws {
        let endpoint = try XCTUnwrap(NWPSRiverFeed.gaugeEndpoint(latitude: 47.61342, longitude: -122.34921))
        let components = try XCTUnwrap(URLComponents(url: endpoint, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "api.water.noaa.gov")
        XCTAssertEqual(components.path, "/nwps/v1/gauges")
        let parameters = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(parameters, ["bbox.xmin": "-122.60", "bbox.ymin": "47.36",
                                    "bbox.xmax": "-122.10", "bbox.ymax": "47.86", "srid": "EPSG_4326"])
        XCTAssertNil(NWPSRiverFeed.gaugeEndpoint(latitude: .nan, longitude: 35))
        XCTAssertEqual(gauge.sourceURL.absoluteString, "https://water.noaa.gov/gauges/squw1")
        let injected = NWPSRiverFeed.Gauge(id: "../x", name: "Injected", latitude: 47, longitude: -122)
        XCTAssertFalse(injected.isValid)
        XCTAssertEqual(injected.sourceURL.absoluteString, "https://water.noaa.gov/gauges")
    }

    func testGaugeCatalogFiltersBoundsAndDummyIDsAndReturnsNearestUniqueRecords() throws {
        let data = Data("""
            {"gauges":[
              {"lid":"FARW1","name":"Far","latitude":47.72,"longitude":-122.1},
              {"lid":"SQUW1","name":"Duplicate farther away","latitude":47.73,"longitude":-122.1},
              {"lid":"SQUW1","name":"Near","latitude":47.63,"longitude":-122.1},
              {"lid":"BADW1","name":"Outside coverage","latitude":46,"longitude":-122.1},
              {"lid":"00000","name":"Dummy","latitude":47.6,"longitude":-122.1},
              {"lid":"MISW1","name":"Missing latitude","longitude":-122.1}
            ]}
            """.utf8)
        let gauges = try NWPSRiverFeed.decodeGauges(data, latitude: 47.6, longitude: -122.1)
        XCTAssertEqual(gauges.map(\.id), ["SQUW1", "FARW1"])
        XCTAssertEqual(gauges.first?.name, "Near")
        XCTAssertTrue(try NWPSRiverFeed.decodeGauges(Data(#"{"gauges":[]}"#.utf8),
                                                    latitude: 47.6, longitude: -122.1).isEmpty)
        XCTAssertThrowsError(try NWPSRiverFeed.decodeGauges(Data("{}".utf8), latitude: 47.6, longitude: -122.1))
    }

    func testKeepsObservationsSeparateFromForecastAndPreservesSourceUnits() throws {
        let checked = try date("2026-12-03T03:00:00Z")
        let data = Data("""
            {
              "observed":{
                "primaryName":"River Discharge","primaryUnits":"kcfs","secondaryName":"Stage","secondaryUnits":"ft",
                "data":[
                  {"validTime":"2026-12-03T01:30:00.500Z","primary":2.49,"secondary":5.6},
                  {"validTime":"2026-12-03T02:30:00Z","generatedTime":"2026-12-03T02:40:00Z","primary":-999,"secondary":5.7},
                  {"validTime":"2026-12-03T02:30:00Z","generatedTime":"2026-12-03T02:35:00Z","primary":200,"secondary":2},
                  {"validTime":"2026-12-03T02:45:00Z","primary":-999,"secondary":-9999},
                  {"validTime":"2026-12-04T02:45:00Z","primary":12,"secondary":15}
                ]
              },
              "forecast":{
                "issuedTime":"2026-12-02T21:12:00Z",
                "primaryName":"Stage","primaryUnits":"ft","secondaryName":"River Discharge","secondaryUnits":"kcfs",
                "data":[
                  {"validTime":"2026-12-03T12:00:00Z","primary":6.2,"secondary":4},
                  {"validTime":"2026-12-03T00:00:00Z","primary":5.6,"secondary":2.55},
                  {"validTime":"2026-12-03T06:00:00Z","primary":6.1,"secondary":3.5}
                ]
              }
            }
            """.utf8)
        let snapshot = try NWPSRiverFeed.decodeReadings(data, gauge: gauge, checkedAt: checked)
        XCTAssertEqual(snapshot.gauge, gauge)
        XCTAssertEqual(snapshot.checkedAt, checked)
        let observation = try XCTUnwrap(snapshot.observation)
        XCTAssertEqual(observation.validAt, try date("2026-12-03T02:30:00Z"))
        XCTAssertEqual(observation.readings, [.init(name: "Stage", value: 5.7, unit: "ft")])
        let forecast = try XCTUnwrap(snapshot.forecast)
        XCTAssertEqual(forecast.issuedAt, try date("2026-12-02T21:12:00Z"))
        XCTAssertEqual(forecast.samples.count, 2)
        XCTAssertEqual(forecast.nextSample(at: checked)?.readings, [
            .init(name: "Stage", value: 6.1, unit: "ft"),
            .init(name: "River Discharge", value: 3.5, unit: "kcfs")
        ])
        XCTAssertNil(forecast.nextSample(at: try date("2026-12-04T03:00:00Z")))
    }

    func testAllowsUnavailableProductsAndDistinguishesExpiredForecast() throws {
        let checked = try date("2026-12-03T03:00:00Z")
        let unavailable = Data("""
            {"observed":null,"forecast":{"issuedTime":"0001-01-01T00:00:00Z","data":[]}}
            """.utf8)
        let empty = try NWPSRiverFeed.decodeReadings(unavailable, gauge: gauge, checkedAt: checked)
        XCTAssertNil(empty.observation)
        XCTAssertNil(empty.forecast)
        let past = Data("""
            {"forecast":{"issuedTime":"2026-12-02T18:00:00Z","primaryName":"Stage","primaryUnits":"ft","data":[
              {"validTime":"2026-12-03T00:00:00Z","primary":-0.9},
              {"validTime":"2026-12-03T02:00:00Z","primary":-0.5}
            ]}}
            """.utf8)
        let snapshot = try NWPSRiverFeed.decodeReadings(past, gauge: gauge, checkedAt: checked)
        let forecast = try XCTUnwrap(snapshot.forecast)
        XCTAssertEqual(forecast.samples.count, 1)
        XCTAssertEqual(forecast.samples.first?.readings.first?.value, -0.5)
        XCTAssertNil(forecast.nextSample(at: checked))
    }

    func testRejectsUnexpectedEnvelopeOrUnverifiableReadingDates() throws {
        let checked = try date("2026-12-03T03:00:00Z")
        for text in [
            #"{}"#,
            #"{"observed":{"primaryName":"Stage","primaryUnits":"ft","data":[{"validTime":"not a timestamp","primary":1}]}}"#,
            #"{"forecast":{"primaryName":"Stage","primaryUnits":"ft","data":[{"validTime":"2026-12-05T00:00:00Z","primary":1}]}}"#
        ] {
            XCTAssertThrowsError(try NWPSRiverFeed.decodeReadings(Data(text.utf8), gauge: gauge, checkedAt: checked))
        }
    }

    private func date(_ value: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: value))
    }
}
