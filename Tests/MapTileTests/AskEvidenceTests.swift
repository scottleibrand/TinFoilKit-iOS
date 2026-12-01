import Foundation
import XCTest
@testable import TinfoilKit

final class AskEvidenceTests: XCTestCase {
    func testSavedAnswerAndCitationExcerptDoNotBecomeReferencePassages() {
        let citationOnly = source("citation-only", text: nil)
        let answer = savedAnswer([citationOnly])
        XCTAssertTrue(AskEvidence.combine([], savedAnswers: [answer], savedWebSources: [],
                                         question: "Where are the batteries?").isEmpty)
    }

    func testSavedSourceTextRemainsCitableAndIsDeduplicated() {
        let directCopy = source("home-checklist", text: "Batteries are in the west cabinet.")
        let retainedCopy = source("emergency-guide", text: "Store batteries in a cool dry place.")
        let answer = savedAnswer([directCopy, retainedCopy])
        let evidence = AskEvidence.combine([], savedAnswers: [answer], savedWebSources: [directCopy],
                                           question: "Where are the batteries?")
        XCTAssertEqual(evidence.map(\.excerpt), [
            "Batteries are in the west cabinet.", "Store batteries in a cool dry place."
        ])
        XCTAssertEqual(Set(evidence.map(\.id)).count, 2)
    }

    func testUnrelatedSavedWebTextDoesNotSuppressLibrarySearch() {
        let weather = source("forecast", text: "Tomorrow will be overcast and cool.")
        XCTAssertTrue(AskEvidence.combine([], savedAnswers: [], savedWebSources: [weather],
                                         question: "Where are the batteries?").isEmpty)
    }

    func testVerifiedEditionWinsOverAliasesAndKeepsPublisherCredit() throws {
        let officialURL = try XCTUnwrap(URL(string: "https://example.org/power"))
        let aliasedURL = try XCTUnwrap(URL(string: "https://example.org/power?utm_source=reference#battery"))
        let personal = OnlineAskSavedSource(
            citation: .init(url: aliasedURL, title: "Personal copy", excerpt: nil),
            resolvedURL: nil, text: "Batteries are in a cabinet.", note: nil
        )
        let verified = OnlineAskSavedSource(
            citation: .init(url: officialURL, title: "Verified guide", excerpt: nil),
            resolvedURL: nil, text: "Keep batteries dry.", note: nil,
            publicWebCredit: .init(publisher: "Reference Agency", edition: "2026", rights: "Public domain", origin: .nearby)
        )
        let evidence = AskEvidence.combine([], savedAnswers: [savedAnswer([personal])], savedWebSources: [personal, verified],
                                           question: "Where are the batteries?")
        XCTAssertEqual(evidence.map(\.excerpt), ["Keep batteries dry."])
        XCTAssertEqual(evidence.map(\.origin), ["Reference Agency · Verified edition 2026"])
        guard case .web(let reopened, _) = try XCTUnwrap(evidence.first) else { return XCTFail("Expected the verified page") }
        XCTAssertEqual(reopened.id, officialURL)
        XCTAssertEqual(reopened.publicWebCredit, verified.publicWebCredit)
    }

    private func source(_ path: String, text: String?) -> OnlineAskSavedSource {
        OnlineAskSavedSource(citation: .init(
            url: URL(string: "https://example.invalid/\(path)")!,
            title: path, excerpt: "Provider snippet says to look in the attic."
        ), resolvedURL: nil, text: text, note: nil)
    }

    private func savedAnswer(_ sources: [OnlineAskSavedSource]) -> OnlineAskSavedAnswer {
        OnlineAskSavedAnswer(provider: .gpt, question: "Where are the batteries?",
                             answer: "The generated answer says to look in the attic.", sources: sources)
    }
}
