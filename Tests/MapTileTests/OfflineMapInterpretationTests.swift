import Foundation
import XCTest
@testable import TinfoilKit

final class OfflineMapInterpretationTests: XCTestCase {
    func testRouteGroundsBothEndpointsAndTheRequestedMode() {
        let question = "Could you get me from Georgetown Waterfront Park to 1735 North Lynn Street on foot?"
        let response = #"{"action":"route","origin":"georgetown waterfront park","destination":"1735 North Lynn Street","mode":"walking"}"#
        XCTAssertEqual(OfflineMapInterpretation.parse(response, for: question),
                       .route(origin: "Georgetown Waterfront Park", destination: "1735 North Lynn Street", mode: .walking))
        XCTAssertNil(OfflineMapInterpretation.parse(response.replacingOccurrences(of: "walking", with: "driving"), for: question))
        XCTAssertNil(OfflineMapInterpretation.parse(response.replacingOccurrences(of: "walking", with: "choose"), for: question))
        XCTAssertNil(OfflineMapInterpretation.parse(#"{"action":"place","destination":"1735 North Lynn Street"}"#, for: question))
        XCTAssertNil(OfflineMapInterpretation.parse(
            #"{"action":"route","destination":"1735 North Lynn Street","mode":"walking"}"#, for: question
        ))
        XCTAssertNil(OfflineMapInterpretation.parse(
            #"{"action":"route","origin":"1735 North Lynn Street","destination":"Georgetown Waterfront Park","mode":"walking"}"#,
            for: question
        ))
    }

    func testPlaceAcceptsOneFencedObjectAndKeepsQuestionSpelling() {
        let question = "Could you put Café  Azul on a map?"
        let response = "```JSON\n" + #"{"action":"place","destination":"café azul"}"# + "\n```"
        XCTAssertEqual(OfflineMapInterpretation.parse(response, for: question), .place("Café Azul"))
        XCTAssertNil(OfflineMapInterpretation.parse(response + "\nOther text.", for: question))
        XCTAssertNil(OfflineMapInterpretation.parse(#"{"action":"place","destination":"Az"}"#, for: question))
    }

    func testNearbyUsesOnlyTheServiceAndOriginNamedInTheQuestion() {
        let question = "Where can we pick up drinking water close to 1735 North Lynn Street?"
        let response = #"{"action":"nearby","service":"drinking_water","origin":"1735 North Lynn Street"}"#
        XCTAssertEqual(OfflineMapInterpretation.parse(response, for: question),
                       .nearby(.drinkingWater, origin: "1735 North Lynn Street", mode: nil))
        XCTAssertNil(OfflineMapInterpretation.parse(response.replacingOccurrences(of: "drinking_water", with: "pharmacy"),
                                                   for: question))
        XCTAssertNil(OfflineMapInterpretation.parse(#"{"action":"nearby","service":"drinking_water"}"#, for: question))
        XCTAssertEqual(OfflineMapInterpretation.parse(#"{"action":"nearby","service":"pharmacy"}"#,
                                                       for: "Could you find the closest drugstore?"),
                       .nearby(.pharmacy, origin: nil, mode: nil))
        XCTAssertNil(OfflineMapInterpretation.parse(#"{"action":"nearby","service":"pharmacy"}"#,
                                                    for: "Find the closest pharmacy or hospital."))
    }

    func testExplicitHomeAndOriginalCoordinatesAreGrounded() {
        let question = "Could you navigate from my Home to .5, -122.3321?"
        let response = #"{"action":"route","origin":"Home","destination":".5, -122.3321","mode":"choose"}"#
        XCTAssertEqual(OfflineMapInterpretation.parse(response, for: question),
                       .route(origin: "Home", destination: ".5, -122.3321", mode: .choose))
        for invalid in ["5, -122.3321", ".5, -122", ".5, 122.3321", ".55, -122.3321"] {
            XCTAssertNil(OfflineMapInterpretation.parse(response.replacingOccurrences(of: ".5, -122.3321", with: invalid),
                                                       for: question))
        }
    }

    func testRouteAndServiceProposalsPreserveLocalityAndMode() {
        let question = "Could you give me walking directions from 7117 Arlington Road, Bethesda to the closest drugstore?"
        let response = #"{"action":"nearby","service":"pharmacy","origin":"7117 Arlington Road, Bethesda","mode":"walking"}"#
        XCTAssertEqual(OfflineMapInterpretation.parse(response, for: question),
                       .nearby(.pharmacy, origin: "7117 Arlington Road, Bethesda", mode: .walking))
        XCTAssertNil(OfflineMapInterpretation.parse(response.replacingOccurrences(of: ", Bethesda", with: ""), for: question))
        XCTAssertNil(OfflineMapInterpretation.parse(
            #"{"action":"nearby","service":"pharmacy","origin":"7117 Arlington Road, Bethesda"}"#, for: question
        ))

        let address = "Could you give me directions from 11 Ocean Drive to Main Street?"
        let route = #"{"action":"route","origin":"11 Ocean Drive","destination":"Main Street","mode":"choose"}"#
        XCTAssertEqual(OfflineMapInterpretation.parse(route, for: address),
                       .route(origin: "11 Ocean Drive", destination: "Main Street", mode: .choose))
    }

    func testProceduresLiveInformationAndCurrentLocationBypassTheModel() {
        for question in [
            "How do I make water safe after an earthquake?",
            "How do I get to sleep?",
            "Where should I go if there is a downed power line?",
            "Which pharmacies near Georgetown are open now?",
            "Can you find an open grocery store near Georgetown?",
            "Can you walk to the hospital from here?",
            "Could you find a hospital near me?",
            "Find the closest hospital to my current position."
        ] {
            XCTAssertFalse(OfflineMapInterpretation.shouldInterpret(question), question)
            XCTAssertNil(OfflineMapInterpretation.parse(#"{"action":"nearby","service":"hospital"}"#, for: question))
        }
    }

    func testRejectsFabricatedFieldsAndOtherOutputShapes() {
        let question = "Could you put Arcadia Library on a map?"
        for response in [
            #"{"action":"place","destination":"Arcadia Library","origin":"Home"}"#,
            #"{"action":"place","destination":"Arcadia Library","hours":"Open until 8 pm"}"#,
            #"{"action":"place","destination":"Arcadia Library","coordinates":[45,-125]}"#,
            #"{"action":"place","destination":"Potomac Library"}"#,
            #"{"action":"http","destination":"Arcadia Library"}"#,
            #"{"action":"reference"}"#,
            #"[{"action":"place","destination":"Arcadia Library"}]"#,
            #"{"action":"place","destination":42}"#
        ] {
            XCTAssertNil(OfflineMapInterpretation.parse(response, for: question), response)
        }
    }

    func testBoundsAndJSONEncodeTheModelInput() throws {
        let question = #"Could you put "Arcadia Library" on a map?"#
        let prompt = try OfflineMapInterpretation.prompt(for: question)
        let decoded = try JSONSerialization.jsonObject(with: Data(prompt.utf8)) as? [String: String]
        XCTAssertEqual(decoded, ["question": question])
        XCTAssertThrowsError(try OfflineMapInterpretation.prompt(for: "How can I repair a radio?"))
        XCTAssertFalse(OfflineMapInterpretation.shouldInterpret(question + String(repeating: "é", count: 256)))
        let response = #"{"action":"place","destination":"Arcadia Library"}"#
        XCTAssertNil(OfflineMapInterpretation.parse(response + String(repeating: " ", count: 1_024), for: question))
    }
}
