import Foundation
import XCTest
@testable import TinfoilKit

final class DesktopPlaceDraftStoreTests: XCTestCase {
    func testReopensAnIncompletePinEditWithExactTextAndOriginalPlace() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DesktopPlaceDraftStore(directory: directory)
        let previous = HouseholdPlace(name: "Old pin", note: "Keep original", latitude: 47, longitude: -122)
        var place = previous
        place.name = ""
        place.note = "Cafe\u{301}\r\n"
        let draft = makeDraft(kind: .pin, previous: previous, place: place, coordinates: "47.6, -")
        try store.save(draft)

        let reopened = DesktopPlaceDraftStore(directory: directory)
        let loaded = try XCTUnwrap(reopened.load(id: draft.id))
        XCTAssertEqual(loaded.previous, previous)
        XCTAssertEqual(loaded.place.id, place.id)
        XCTAssertEqual(loaded.place.name, "")
        XCTAssertEqual(Array(loaded.place.note.utf8), Array(place.note.utf8))
        XCTAssertEqual(loaded.coordinates, "47.6, -")
        XCTAssertEqual(try reopened.drafts().map(\.id), [draft.id])
        try reopened.remove(id: draft.id)
        XCTAssertNil(try store.load(id: draft.id))
    }

    func testIdentitySeparatesDesktopKitsAndTargetsAndSurvivesRebasing() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DesktopPlaceDraftStore(directory: directory)
        let pin = HouseholdPlace(name: "Main gate", latitude: 47, longitude: -122)
        let home = HouseholdPlace(name: "Home", latitude: 47, longitude: -122)
        let westPin = makeDraft(kind: .pin, place: pin)
        let eastPin = makeDraft(kit: 2, kind: .pin, place: pin)
        let westHome = makeDraft(kind: .home, place: home)
        let eastHome = makeDraft(kit: 2, kind: .home, place: home)
        let secondPin = makeDraft(kind: .pin, place: HouseholdPlace(name: "Side gate", latitude: 47, longitude: -122))
        let ids = Set([westPin.id, eastPin.id, westHome.id, eastHome.id, secondPin.id])
        XCTAssertEqual(ids.count, 5)
        for draft in [westPin, eastPin, westHome, eastHome, secondPin] { try store.save(draft) }

        var updatedPin = pin
        updatedPin.name = "New gate"
        let rebasedPin = makeDraft(kind: .pin, previous: pin, place: updatedPin, coordinates: "47.3, -121.7")
        XCTAssertEqual(rebasedPin.id, westPin.id)
        try store.save(rebasedPin)
        XCTAssertEqual(try store.load(id: westPin.id)?.previous, pin)
        XCTAssertEqual(try store.load(id: eastPin.id)?.place, pin)
        XCTAssertEqual(Set(try store.drafts().map(\.id)), ids)

        let replacementHome = makeDraft(kind: .home, previous: home, place: updatedPin)
        XCTAssertEqual(replacementHome.id, westHome.id)
    }

    func testInvalidPinBaseAndOversizedInputCannotReplaceSavedDraft() throws {
        let directory = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DesktopPlaceDraftStore(directory: directory)
        let pin = HouseholdPlace(name: "Gate", latitude: 47, longitude: -122)
        let valid = makeDraft(kind: .pin, previous: pin, place: pin, coordinates: "47, -122")
        try store.save(valid)
        let otherPin = HouseholdPlace(name: "Unrelated", latitude: 48, longitude: -122)
        XCTAssertThrowsError(try store.save(makeDraft(kind: .pin, previous: otherPin, place: pin)))
        let tooLong = String(repeating: "1", count: 2_049)
        XCTAssertThrowsError(try store.save(makeDraft(kind: .pin, previous: pin, place: pin, coordinates: tooLong)))
        let invalidKit = DesktopPlaceDraftStore.Draft(kitID: "Unverified", kitName: valid.kitName, kind: .pin,
                                                     previous: nil, place: pin, coordinates: "")
        XCTAssertThrowsError(try store.save(invalidKit))
        XCTAssertEqual(try store.load(id: valid.id)?.coordinates, valid.coordinates)
        XCTAssertEqual(try store.drafts().map(\.id), [valid.id])
    }

    private func makeDraft(kit: Int = 1, kind: DesktopPlaceDraftStore.Draft.Kind, previous: HouseholdPlace? = nil,
                           place: HouseholdPlace, coordinates: String = "") -> DesktopPlaceDraftStore.Draft {
        .init(kitID: String(format: "%064x", kit), kitName: "Desktop kit", kind: kind,
              previous: previous, place: place, coordinates: coordinates)
    }

    private func temporaryFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
