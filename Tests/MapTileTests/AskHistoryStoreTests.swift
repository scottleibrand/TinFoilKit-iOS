import Foundation
import XCTest
@testable import TinfoilKit

final class AskHistoryStoreTests: XCTestCase {
    func testRoundTripPreservesCitationOrderAndExactPDFReference() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let threadID = UUID()
        let archiveID = UUID()
        let pdfPath = "tinfoil-pdf-page:17/C/Data/An emergency manual.pdf"
        let webURL = try XCTUnwrap(URL(string: "https://example.org/guidance?section=water"))
        let sources = [
            AskHistorySource(title: "Manual, page 18", origin: "Installed guide", excerpt: "Original PDF excerpt.",
                             location: .archive(id: archiveID, path: pdfPath)),
            AskHistorySource(title: "Saved guidance", origin: "example.org", excerpt: "Original web excerpt.",
                             location: .web(webURL))
        ]
        let first = AskHistoryTurn(date: Date(timeIntervalSinceReferenceDate: 1),
                                   question: "  Water safety\nreference", answer: "Start here [2]. See the manual [1].",
                                   quoteIndices: [1, 0], sources: sources, modelTitle: "Apple Intelligence")
        let second = AskHistoryTurn(date: Date(timeIntervalSinceReferenceDate: 2), question: "Is there a newer edition?",
                                    answer: nil, quoteIndices: [0], sources: sources)
        let store = AskHistoryStore(directory: directory)
        try await store.append(first, to: threadID)
        let saved = try await store.append(second, to: threadID)
        let reopened = try await AskHistoryStore(directory: directory).threads()
        XCTAssertEqual(reopened, [saved])
        XCTAssertEqual(saved.id, threadID)
        XCTAssertEqual(saved.updatedAt, second.date)
        XCTAssertEqual(saved.title, "Water safety reference")
        XCTAssertEqual(saved.turns, [first, second])
        XCTAssertEqual(saved.turns.first?.sources.first?.location, .archive(id: archiveID, path: pdfPath))
    }

    func testOnlyAnAnswerToTheLatestIdenticalQuoteReplacesIt() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let threadID = UUID()
        let store = AskHistoryStore(directory: directory)
        let source = sampleSource
        let initial = AskHistoryTurn(question: "First question", answer: nil, quoteIndices: [0], sources: [source])
        try await store.append(initial, to: threadID)
        let followUp = AskHistoryTurn(question: "Follow-up", answer: nil, quoteIndices: [0], sources: [source])
        let appended = try await store.append(followUp, to: threadID, replacingLastQuote: true)
        XCTAssertEqual(appended.turns, [initial, followUp])

        let answered = AskHistoryTurn(question: "Follow-up", answer: "See the guide [1].",
                                      quoteIndices: [], sources: [source])
        let replaced = try await store.append(answered, to: threadID, replacingLastQuote: true)
        XCTAssertEqual(replaced.turns, [initial, answered])
        let retried = try await store.append(answered, to: threadID, replacingLastQuote: true)
        XCTAssertEqual(retried, replaced)
        let secondOpinion = AskHistoryTurn(question: "Follow-up", answer: "The guide explains it [1].",
                                           quoteIndices: [], sources: [source], modelTitle: "Gemma 4 E2B")
        let compared = try await store.append(secondOpinion, to: threadID, replacingLastQuote: true)
        XCTAssertEqual(compared.turns, [initial, answered, secondOpinion])
    }

    func testMalformedSiblingDoesNotPreventListingOrAppendingAndCanBeCleared() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AskHistoryStore(directory: directory)
        let threadID = UUID()
        let valid = AskHistoryTurn(question: "Reference?", answer: nil, quoteIndices: [0], sources: [sampleSource])
        let saved = try await store.append(valid, to: threadID)
        let corrupt = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        try Data("corrupt thread".utf8).write(to: corrupt)
        let before = try await store.threads()
        XCTAssertEqual(before, [saved])
        let second = UUID()
        try await store.append(valid, to: second)
        try await store.delete(threadID)
        let remaining = try await store.threads()
        XCTAssertEqual(remaining.map(\.id), [second])
        try await store.clear()
        let after = try await store.threads()
        XCTAssertTrue(after.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: corrupt.path))
    }

    func testInvalidOrIncompleteTurnIsNotSaved() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AskHistoryStore(directory: directory)
        let source = sampleSource
        let invalid = [
            AskHistoryTurn(question: "Question", answer: nil, quoteIndices: [], sources: [source]),
            AskHistoryTurn(question: "Question", answer: " ", quoteIndices: [0], sources: [source]),
            AskHistoryTurn(question: "Question", answer: nil, quoteIndices: [1], sources: [source]),
            AskHistoryTurn(question: "Question", answer: nil, quoteIndices: [0, 0], sources: [source]),
            AskHistoryTurn(question: "Question", answer: "Some text", quoteIndices: [], sources: []),
            AskHistoryTurn(question: " ", answer: nil, quoteIndices: [0], sources: [source])
        ]
        for turn in invalid {
            do {
                try await store.append(turn, to: UUID())
                XCTFail("Accepted a result without complete evidence")
            } catch AskHistoryStore.Error.invalidTurn {
                continue
            }
        }
        let saved = try await store.threads()
        XCTAssertTrue(saved.isEmpty)
    }

    private var sampleSource: AskHistorySource {
        AskHistorySource(title: "Reference", origin: "Guide", excerpt: "Matching text.",
                         location: .archive(id: UUID(), path: "C/Reference"))
    }
}
