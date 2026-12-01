import Foundation
import XCTest
@testable import TinfoilKit

final class HouseholdFamilyEditingTests: XCTestCase {
    @MainActor
    func testLiveNotesFreezeWhenEditingIsDisabledAndRejectStaleForms() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("household.json")
        let store = HouseholdStore(file: file)
        let sharedHome = HouseholdPlace(name: "Shared home", latitude: 47, longitude: -122)
        try store.setHome(sharedHome)
        try store.saveNotes("Shared notes")
        let editing = HouseholdFamilyEditing(store: store, snapshot: store.snapshot, includesNotes: true,
                                             includesPins: false, enabled: false)
        let newHome = HouseholdPlace(name: "New private home", latitude: 48, longitude: -122)
        try store.setHome(newHome)
        try store.saveNotes("Host's later notes")
        XCTAssertEqual(editing.view().snapshot.notes, "Shared notes")
        XCTAssertNil(editing.view().form)

        editing.enabled = true
        let first = try XCTUnwrap(editing.view().form)
        XCTAssertEqual(first.notes, "Host's later notes")
        XCTAssertNil(first.pins)
        XCTAssertEqual(editing.view().snapshot.home, sharedHome)
        let guest = HouseholdFamilyEditRequest(revision: first.revision, operation: .notes, notes: "Family notes",
                                              pinID: nil, pin: nil)
        try store.saveNotes("Another host edit")
        XCTAssertEqual(editing.apply(guest), .conflict)
        XCTAssertEqual(store.snapshot.notes, "Another host edit")
        let current = try XCTUnwrap(editing.view().form)
        let updated = HouseholdFamilyEditRequest(revision: current.revision, operation: .notes, notes: "Family notes",
                                                pinID: nil, pin: nil)
        XCTAssertEqual(editing.apply(updated), .saved)
        XCTAssertEqual(HouseholdStore(file: file).snapshot.notes, "Family notes")

        try store.saveNotes("Host edit before turning off")
        editing.enabled = false
        try store.saveNotes("Private host edit after turning off")
        XCTAssertEqual(editing.view().snapshot.notes, "Host edit before turning off")
        XCTAssertEqual(editing.view().snapshot.home, sharedHome)
        XCTAssertNil(editing.view().form)
        XCTAssertEqual(editing.apply(updated), .denied)
        editing.enabled = true
        let last = try XCTUnwrap(editing.view().form)
        XCTAssertNotEqual(last.revision, current.revision)
        XCTAssertEqual(last.notes, "Private host edit after turning off")
    }

    @MainActor
    func testPinsStayWithinSelectedScopeAndRetainDesktopMetadata() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("household.json")
        let store = HouseholdStore(file: file)
        let shared = HouseholdPlace(name: "Shared", note: "North entrance", latitude: 47, longitude: -122,
                                    desktopPinID: "desktop-id", desktopHomeZoom: 14)
        let hidden = HouseholdPlace(name: "Private", latitude: 48, longitude: -122)
        try store.saveNotes("Private notes")
        try store.savePin(shared)
        let editing = HouseholdFamilyEditing(store: store, snapshot: store.snapshot, includesNotes: false,
                                             includesPins: true, enabled: true)
        let first = try XCTUnwrap(editing.view().form)
        try store.savePin(hidden)
        XCTAssertEqual(editing.view().form?.revision, first.revision)
        XCTAssertNil(first.pins?.first?.desktopPinID)
        XCTAssertNil(first.pins?.first?.desktopHomeZoom)
        XCTAssertNil(first.notes)
        XCTAssertEqual(editing.view().snapshot.notes, "")

        let input = HouseholdFamilyEditRequest.Pin(name: "New name", note: "New note", latitude: 47, longitude: -123)
        let hiddenEdit = HouseholdFamilyEditRequest(revision: first.revision, operation: .updatePin, notes: nil,
                                                   pinID: hidden.id, pin: input)
        XCTAssertEqual(editing.apply(hiddenEdit), .denied)
        let sharedEdit = HouseholdFamilyEditRequest(revision: first.revision, operation: .updatePin, notes: nil,
                                                   pinID: shared.id, pin: input)
        XCTAssertEqual(editing.apply(sharedEdit), .saved)
        let persisted = try XCTUnwrap(HouseholdStore(file: file).snapshot.pins.first)
        XCTAssertEqual(persisted.name, "New name")
        XCTAssertEqual(persisted.desktopPinID, "desktop-id")
        XCTAssertEqual(persisted.desktopHomeZoom, 14)

        let revision = try XCTUnwrap(editing.view().form).revision
        let add = HouseholdFamilyEditRequest(revision: revision, operation: .addPin, notes: nil, pinID: nil, pin: input)
        XCTAssertEqual(editing.apply(add), .saved)
        let updated = try XCTUnwrap(editing.view().form)
        let guest = try XCTUnwrap(updated.pins?.last)
        XCTAssertNotEqual(guest.id, shared.id)
        XCTAssertEqual(updated.pins?.map(\.id), [shared.id, guest.id])
        let remove = HouseholdFamilyEditRequest(revision: updated.revision, operation: .removePin, notes: nil,
                                                pinID: guest.id, pin: nil)
        XCTAssertEqual(editing.apply(remove), .saved)
        XCTAssertEqual(editing.view().form?.pins?.map(\.id), [shared.id])
        XCTAssertEqual(store.snapshot.pins.last, hidden)
    }

    @MainActor
    func testRejectsMalformedPayloadWithoutChangingDataOrRevision() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HouseholdStore(file: directory.appendingPathComponent("household.json"))
        let editing = HouseholdFamilyEditing(store: store, snapshot: store.snapshot, includesNotes: true,
                                             includesPins: true, enabled: true)
        let revision = try XCTUnwrap(editing.view().form).revision
        let invalid = HouseholdFamilyEditRequest.Pin(name: "Storm\nShelter", note: "", latitude: 91, longitude: 0)
        XCTAssertEqual(editing.apply(.init(revision: revision, operation: .addPin, notes: nil, pinID: nil,
                                           pin: invalid)), .invalid)
        XCTAssertEqual(editing.apply(.init(revision: revision, operation: .notes,
                                           notes: String(repeating: "x", count: 100_001), pinID: nil, pin: nil)),
                       .invalid)
        XCTAssertEqual(editing.apply(.init(revision: revision, operation: .notes,
                                           notes: "Hidden control \u{0000}", pinID: nil, pin: nil)), .invalid)
        XCTAssertEqual(editing.view().form?.revision, revision)
        XCTAssertEqual(store.snapshot, HouseholdSnapshot())
    }
}
