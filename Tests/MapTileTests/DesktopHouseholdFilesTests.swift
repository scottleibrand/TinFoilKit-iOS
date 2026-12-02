import Foundation
import XCTest
@testable import TinfoilKit

final class DesktopHouseholdFilesTests: XCTestCase {
    func testDesktopPlaceEditsValidateCoordinatesAndKeepWireIdentity() throws {
        let data = Data("""
            {"home":{"label":"Desktop home","lat":47.123456789,"lon":-122.4,"zoom":14},
             "pins":[{"id":"UPSTREAM-pin_12","name":"Gate","note":"North","lat":47.6,"lon":-122.3}]}
            """.utf8)
        let places = try DesktopHouseholdFiles.sharedPlaces(data)
        let pin = try XCTUnwrap(places.pins.first)
        XCTAssertEqual(DesktopHouseholdFiles.desktopID(for: pin), "UPSTREAM-pin_12")
        let pinJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: DesktopHouseholdFiles.pinEditBody(pin)) as? [String: Any])
        XCTAssertEqual(Set(pinJSON.keys), ["name", "note", "lat", "lon"])
        XCTAssertEqual(pinJSON["note"] as? String, "North")
        var composed = pin
        composed.note = "Café"
        var decomposed = composed
        decomposed.note = "Cafe\u{301}"
        XCTAssertFalse(DesktopHouseholdFiles.representsSamePin(composed, decomposed))
        let home = try XCTUnwrap(places.home)
        let homeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: DesktopHouseholdFiles.homeEditBody(home)) as? [String: Any])
        XCTAssertEqual(homeJSON["lat"] as? Double, 47.123456789)
        XCTAssertEqual(homeJSON["zoom"] as? Double, 14)
        XCTAssertThrowsError(try DesktopHouseholdFiles.sharedPlaces(Data(#"{"home":null}"#.utf8)))
        XCTAssertThrowsError(try DesktopHouseholdFiles.pinEditBody(
            HouseholdPlace(name: "Off map", latitude: 91, longitude: 0)
        ))
    }

    func testSharedNotesSaveCarriesTheDisplayedVersionAndPreservesUnicode() throws {
        let loaded = try DesktopKitConnection.SharedNotes(response: Data(
            #"{"text":"Earlier draft","version":"0123456789abcdef"}"#.utf8
        ))
        let body = try loaded.saveBody(text: "北口で会う 🚰")
        let saved = try DesktopKitConnection.SharedNotes(response: body)
        XCTAssertEqual(saved.text, "北口で会う 🚰")
        XCTAssertEqual(saved.version, loaded.version)
        let composed = try DesktopKitConnection.SharedNotes(response: loaded.saveBody(text: "é"))
        XCTAssertTrue(composed.matches("é"))
        XCTAssertFalse(composed.matches("e\u{301}"))
        let empty = try DesktopKitConnection.SharedNotes(response: Data(#"{"text":"","version":""}"#.utf8))
        XCTAssertEqual(try DesktopKitConnection.SharedNotes(response: empty.saveBody(text: "New notes")).version, "")
    }

    func testSharedNotesRejectMalformedVersionsAndOversizedEdits() throws {
        XCTAssertThrowsError(try DesktopKitConnection.SharedNotes(response: Data(#"{"text":"Missing version"}"#.utf8)))
        XCTAssertThrowsError(try DesktopKitConnection.SharedNotes(response: Data(
            #"{"text":"Unexpected version","version":"old"}"#.utf8
        )))
        let loaded = try DesktopKitConnection.SharedNotes(response: Data(#"{"text":"","version":""}"#.utf8))
        XCTAssertNoThrow(try loaded.saveBody(text: String(repeating: "é", count: 100_000)))
        XCTAssertThrowsError(try loaded.saveBody(text: String(repeating: "x", count: 100_001)))
    }

    func testPairedCopyAppliesOnlySelectedChangesAndKeepsPhoneOnlyData() throws {
        let phonePin = HouseholdPlace(name: "Phone pin", latitude: 1, longitude: 2)
        let supply = HouseholdResource(name: "Water", category: .water, quantity: 10, quantityUnit: .liters,
                                       dailyUse: 2, dailyUseUnit: .liters)
        let current = HouseholdSnapshot(notes: "Phone notes", pins: [phonePin], resources: [supply])
        let notes = Data(#"{"text":"Desktop notes","version":"fixture"}"#.utf8)
        let places = Data("""
            {"home":{"label":"Desktop home","lat":47.5,"lon":-122.2},
             "pins":[{"id":"meeting-point","name":"Meeting point","lat":47.6,"lon":-122.3}]}
            """.utf8)
        let copy = try DesktopHouseholdFiles.SharedCopy(notesResponse: notes, placesResponse: places, current: current)
        XCTAssertTrue(copy.hasChanges)
        let saved = copy.applying(notes: false, home: true, pins: true)
        XCTAssertEqual(saved.notes, current.notes)
        XCTAssertEqual(saved.home?.name, "Desktop home")
        XCTAssertEqual(saved.pins.map(\.name), ["Phone pin", "Meeting point"])
        XCTAssertEqual(saved.resources, current.resources)

        let renamed = Data(#"{"pins":[{"id":"meeting-point","name":"North door","lat":47.6,"lon":-122.3}]}"#.utf8)
        let second = try DesktopHouseholdFiles.SharedCopy(notesResponse: notes, placesResponse: renamed, current: saved)
        let updated = second.applying(notes: true, home: true, pins: true)
        XCTAssertEqual(updated.notes, "Desktop notes")
        XCTAssertEqual(updated.home, saved.home)
        XCTAssertEqual(updated.pins.map(\.name), ["Phone pin", "North door"])
        XCTAssertEqual(updated.pins.map(\.id), saved.pins.map(\.id))
        XCTAssertEqual(updated.resources, saved.resources)
    }

    func testEmptyPairedCopyDoesNotClearPhoneDataAndMalformedCopyIsRejected() throws {
        let current = HouseholdSnapshot(notes: "Keep", home: HouseholdPlace(name: "Home", latitude: 1, longitude: 2),
                                        pins: [HouseholdPlace(name: "Gate", latitude: 3, longitude: 4)])
        let places = Data(#"{"home":null,"pins":[]}"#.utf8)
        let empty = try DesktopHouseholdFiles.SharedCopy(notesResponse: Data(#"{"text":""}"#.utf8),
                                                        placesResponse: places, current: current)
        XCTAssertFalse(empty.hasChanges)
        XCTAssertEqual(empty.applying(notes: true, home: true, pins: true), current)
        XCTAssertThrowsError(try DesktopHouseholdFiles.SharedCopy(notesResponse: Data("{}".utf8),
                                                                  placesResponse: places, current: current))
        XCTAssertThrowsError(try DesktopHouseholdFiles.SharedCopy(notesResponse: Data(#"{"text":"Valid"}"#.utf8),
                                                                  placesResponse: Data("{}".utf8), current: current))
    }

    func testImportKeepsOmittedFilesAndPlacesKeys() throws {
        let home = HouseholdPlace(name: "Existing home", latitude: 47.5, longitude: -122.2)
        let pin = HouseholdPlace(name: "Existing pin", latitude: 47.6, longitude: -122.3)
        let snapshot = HouseholdSnapshot(notes: "Existing notes", home: home, pins: [pin])
        let notes = Data([0xef, 0xbb, 0xbf]) + Data("Meeting point\r\nCall first".utf8)
        let updated = try DesktopHouseholdFiles.applying(notes: notes, to: snapshot)
        XCTAssertEqual(updated.notes, "Meeting point\r\nCall first")
        XCTAssertEqual(updated.home, home)
        XCTAssertEqual(updated.pins, [pin])

        let homeOnly = Data(#"{"home":null,"unrelated":1}"#.utf8)
        let withoutHome = try DesktopHouseholdFiles.applying(places: homeOnly, to: updated)
        XCTAssertNil(withoutHome.home)
        XCTAssertEqual(withoutHome.pins, [pin])
        XCTAssertEqual(withoutHome.notes, updated.notes)

        let cleared = try DesktopHouseholdFiles.applying(
            notes: Data(), places: Data(#"{"pins":[]}"#.utf8), to: withoutHome
        )
        XCTAssertEqual(cleared, HouseholdSnapshot())
    }

    func testDesktopAndNativePinIDsStayStable() throws {
        let native = UUID(uuidString: "eca36d86-ee9d-44bd-a86b-0cc26a6cd876")!
        let raw = Data("""
            {"home":{"lat":47.5,"lon":-122.2,"label":"","zoom":15},
             "pins":[{"id":"msp6mzkabcd","name":"Meeting point","note":"North door","lat":47.6,"lon":-122.3},
                     {"id":"\(native)","name":"Shelter","lat":47.7,"lon":-122.4}]}
            """.utf8)
        let first = try DesktopHouseholdFiles.applying(places: raw, to: HouseholdSnapshot(notes: "Keep"))
        XCTAssertEqual(first.home?.name, "Home")
        XCTAssertEqual(first.pins.last?.id, native)
        XCTAssertEqual(first.pins.first?.note, "North door")
        XCTAssertEqual(first, try DesktopHouseholdFiles.applying(places: raw, to: HouseholdSnapshot(notes: "Keep")))
        var edited = first
        edited.pins[0].name = "Meet at the north door"
        let backup = try HouseholdBackup.encode(edited)
        let restored = try HouseholdBackup.importing(backup, as: .native, into: HouseholdSnapshot())
        let desktopPlaces = try DesktopHouseholdFiles.encodePlaces(restored)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: desktopPlaces) as? [String: Any])
        let home = try XCTUnwrap(json["home"] as? [String: Any])
        let pins = try XCTUnwrap(json["pins"] as? [[String: Any]])
        XCTAssertEqual(home["zoom"] as? Double, 15)
        XCTAssertEqual(pins.compactMap { $0["id"] as? String }, ["msp6mzkabcd", native.uuidString])
        XCTAssertEqual(pins.first?["name"] as? String, "Meet at the north door")
        let reopened = try DesktopHouseholdFiles.applying(
            notes: DesktopHouseholdFiles.encodeNotes(restored), places: desktopPlaces,
            to: HouseholdSnapshot()
        )
        XCTAssertEqual(reopened, edited)
    }

    func testUpdatingDesktopHomeKeepsPhoneOnlyNoteAtTheSameLocation() throws {
        let home = HouseholdPlace(name: "Original", note: "Side entrance", latitude: 47.5, longitude: -122.2,
                                  desktopHomeZoom: 16)
        let pin = HouseholdPlace(name: "Meeting point", latitude: 47.6, longitude: -122.3)
        let snapshot = HouseholdSnapshot(notes: "Keep", home: home, pins: [pin])
        let same = Data(#"{"home":{"lat":47.5,"lon":-122.2,"label":"Renamed"}}"#.utf8)
        let refreshed = try DesktopHouseholdFiles.applying(places: same, to: snapshot)
        XCTAssertEqual(refreshed.home?.name, "Renamed")
        XCTAssertEqual(refreshed.home?.note, home.note)
        XCTAssertEqual(refreshed.home?.desktopHomeZoom, 16)
        XCTAssertEqual(refreshed.notes, snapshot.notes)
        XCTAssertEqual(refreshed.pins, snapshot.pins)

        let moved = Data(#"{"home":{"lat":47.6,"lon":-122.2,"label":"New Home","zoom":12}}"#.utf8)
        let relocated = try DesktopHouseholdFiles.applying(places: moved, to: refreshed)
        XCTAssertEqual(relocated.home?.note, "")
        XCTAssertNil(relocated.home?.desktopHomeZoom)
    }

    func testExportIgnoresDesktopPinIDThatBelongsToAnotherPin() throws {
        let original = Data(#"{"pins":[{"id":"desktop-pin","name":"Gate","lat":0,"lon":0}]}"#.utf8)
        var snapshot = try DesktopHouseholdFiles.applying(places: original, to: HouseholdSnapshot())
        let local = HouseholdPlace(name: "Local", latitude: 1, longitude: 1, desktopPinID: "desktop-pin")
        snapshot.pins.append(local)
        let encoded = try DesktopHouseholdFiles.encodePlaces(snapshot)
        let reloaded = try DesktopHouseholdFiles.applying(places: encoded, to: HouseholdSnapshot())
        XCTAssertEqual(reloaded.pins.map(\.id), snapshot.pins.map(\.id))
        XCTAssertEqual(reloaded.pins.first?.desktopPinID, "desktop-pin")
        XCTAssertNil(reloaded.pins.last?.desktopPinID)
    }

    func testInvalidDataFailsInsteadOfDroppingHouseholdRecords() throws {
        let base = HouseholdSnapshot(notes: "Keep these notes")
        XCTAssertThrowsError(try DesktopHouseholdFiles.applying(notes: Data([0xff]), to: base))
        XCTAssertThrowsError(try DesktopHouseholdFiles.applying(places: Data(#"{"pins":null}"#.utf8), to: base))
        XCTAssertThrowsError(try DesktopHouseholdFiles.applying(
            places: Data(#"{"home":{"lat":91,"lon":12}}"#.utf8), to: base
        ))
        XCTAssertThrowsError(try DesktopHouseholdFiles.applying(
            places: Data(#"{"pins":[{"id":"same","name":"A","lat":0,"lon":0},{"id":"same","name":"B","lat":0,"lon":0}]}"#.utf8),
            to: base
        ))
    }
}
