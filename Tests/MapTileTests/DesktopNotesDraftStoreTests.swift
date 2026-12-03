import Foundation
import XCTest
@testable import TinfoilKit

final class DesktopNotesDraftStoreTests: XCTestCase {
    func testReopensDraftsForSeparateDesktopIdentitiesAndPreservesExactBytes() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let directory = folder.appendingPathComponent("Drafts")
        let store = DesktopNotesDraftStore(directory: directory)
        let first = try draft(id: 1, name: "North kit", text: "Cafe\u{301}")
        let second = try draft(id: 2, name: "East kit", text: "Use the east entrance.")
        XCTAssertTrue(try store.drafts().isEmpty)
        try store.save(first)
        try store.save(second)

        let reopened = DesktopNotesDraftStore(directory: directory)
        XCTAssertEqual(try reopened.drafts().map(\.id), [second.id, first.id])
        let loaded = try XCTUnwrap(reopened.load(id: first.id))
        XCTAssertEqual(Array(loaded.text.utf8), Array(first.text.utf8))
        XCTAssertEqual(loaded.base, first.base)
        XCTAssertEqual(try reopened.load(id: second.id)?.text, second.text)
        let file = directory.appendingPathComponent(first.id + ".json")
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["id", "kitName", "base", "text"])

        try reopened.remove(id: first.id)
        try reopened.remove(id: first.id)
        XCTAssertNil(try store.load(id: first.id))
        XCTAssertEqual(try store.load(id: second.id)?.text, second.text)
    }

    func testBadEntriesCannotHideAnotherDraftOrFollowLinks() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let directory = folder.appendingPathComponent("Drafts")
        let store = DesktopNotesDraftStore(directory: directory)
        let good = try draft(id: 1)
        let corrupt = try draft(id: 2)
        let linked = try draft(id: 3)
        try store.save(good)
        try Data("damaged".utf8).write(to: directory.appendingPathComponent(corrupt.id + ".json"))
        let target = folder.appendingPathComponent("Outside")
        let outsideBytes = try JSONEncoder().encode(linked)
        try outsideBytes.write(to: target)
        let link = directory.appendingPathComponent(linked.id + ".json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertEqual(try store.drafts().map(\.id), [good.id])
        XCTAssertThrowsError(try store.load(id: corrupt.id))
        XCTAssertThrowsError(try store.save(corrupt))
        XCTAssertThrowsError(try store.load(id: linked.id))
        XCTAssertThrowsError(try store.save(linked))
        XCTAssertThrowsError(try store.remove(id: linked.id))
        XCTAssertThrowsError(try store.load(id: "../Outside"))
        XCTAssertEqual(try Data(contentsOf: target), outsideBytes)
    }

    func testFullStoreKeepsExistingDraftsAndStillAllowsEditingThem() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DesktopNotesDraftStore(directory: folder)
        for index in 0..<16 { try store.save(draft(id: index)) }

        XCTAssertThrowsError(try store.save(draft(id: 16)))
        XCTAssertEqual(try store.drafts().count, 16)
        XCTAssertEqual(try store.load(id: id(0))?.text, "Local change")
        try store.save(draft(id: 0, text: "Revised local change"))
        XCTAssertEqual(try store.load(id: id(0))?.text, "Revised local change")
        try store.remove(id: id(1))
        try store.save(draft(id: 16))
        XCTAssertEqual(try store.drafts().count, 16)
    }

    func testRejectsOversizedTextAndInvalidBaseWithoutReplacingValidDraft() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DesktopNotesDraftStore(directory: folder)
        let existing = try draft(id: 0)
        try store.save(existing)

        let oversized = try draft(id: 0, text: String(repeating: "a", count: 100_001))
        XCTAssertThrowsError(try store.save(oversized))
        let invalidBase = try JSONDecoder().decode(DesktopKitConnection.SharedNotes.self, from: Data(
            #"{"text":"Original","version":"bad-version"}"#.utf8
        ))
        let invalid = DesktopNotesDraftStore.Draft(id: existing.id, kitName: existing.kitName,
                                                   base: invalidBase, text: "Would replace draft")
        XCTAssertThrowsError(try store.save(invalid))
        XCTAssertEqual(try store.load(id: existing.id)?.text, existing.text)
    }

    private func draft(id number: Int, name: String = "Desktop kit",
                       text: String = "Local change") throws -> DesktopNotesDraftStore.Draft {
        let base = try DesktopKitConnection.SharedNotes(response: Data(
            #"{"text":"Original","version":"0123456789abcdef"}"#.utf8
        ))
        return .init(id: id(number), kitName: name, base: base, text: text)
    }

    private func id(_ number: Int) -> String {
        String(format: "%064x", number)
    }

    private func temporaryFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
