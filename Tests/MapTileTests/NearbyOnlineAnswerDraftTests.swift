import Foundation
import XCTest
@testable import TinfoilKit

final class NearbyOnlineAnswerDraftTests: XCTestCase {
    func testGPTSharesOnlyRenderedOriginalReferencesAndPlainReviewedText() throws {
        let first = source("https://news.example.org/search-hit", title: "Unreferenced search hit", text: "Unrelated content")
        let cited = source("https://publisher.example.org/water?utm_source=chatgpt.com#summary", title: "Publisher report",
                           excerpt: "Provider-supplied snippet", text: "Capture from the actual publisher.")
        let answer = "**Clean water** [see notes](https://user:secret@example.org/stash?token=bad). \(anchor(2, cited))"
        let entry = OnlineAskSavedAnswer(savedAt: Date(timeIntervalSince1970: 1_724_000_000), provider: .gpt,
                                         question: "A question I might omit", answer: answer, sources: [first, cited])
        let draft = try XCTUnwrap(NearbyOnlineAnswerDraft(entry))
        XCTAssertEqual(draft.provider, .gpt)
        XCTAssertEqual(draft.date, entry.savedAt)
        XCTAssertEqual(draft.question, entry.question)
        XCTAssertEqual(draft.answer, "Clean water see notes. [2]")
        XCTAssertEqual(draft.citations.map(\.citation.number), [2])
        let reference = try XCTUnwrap(draft.citations.first)
        XCTAssertEqual(reference.citation.url?.absoluteString, "https://publisher.example.org/water")
        XCTAssertEqual(reference.citation.origin, "publisher.example.org")
        XCTAssertEqual(reference.citation.title, "Publisher report")
        XCTAssertEqual(reference.publisherText, "Capture from the actual publisher.")
        XCTAssertNil(reference.citation.excerpt)

        let snapshot = try draft.payload(question: nil, answer: "Redacted summary [2].")
        let bytes = try snapshot.encoded()
        XCTAssertEqual(try NearbySharedText.decode(bytes), snapshot)
        XCTAssertEqual(snapshot.kind, .onlineAnswer)
        XCTAssertNil(snapshot.question)
        XCTAssertNil(snapshot.citations.first?.excerpt)
        let wire = String(decoding: bytes, as: UTF8.self)
        for forbidden in ["search-hit", "Provider-supplied", "Capture from", "secret", "token", "utm_source", "#summary",
                          "A question I might omit"] {
            XCTAssertFalse(wire.contains(forbidden))
        }
    }

    func testClaudeRequiresOriginalReferencesAndOptionalPublisherText() throws {
        let first = source("https://example.org/first", title: "First", excerpt: "Provider-only snippet")
        let second = source("https://example.org/second", title: "Second", excerpt: "Agent excerpt", text: "Café publisher text.")
        let entry = OnlineAskSavedAnswer(provider: .claude, question: "Private question",
                                         answer: "One. \(anchor(1, first)) Two. \(anchor(2, second)) \(anchor(1, first))",
                                         sources: [first, second])
        let draft = try XCTUnwrap(NearbyOnlineAnswerDraft(entry))
        XCTAssertEqual(draft.provider, .claude)
        XCTAssertNil(draft.citations.first?.publisherText)
        XCTAssertThrowsError(try draft.payload(question: nil, answer: "Reduced [1]."))
        XCTAssertThrowsError(try draft.payload(question: nil, answer: "More [1] [2] [3]."))
        XCTAssertThrowsError(try draft.payload(question: nil, answer: "Changed [01] [2]."))
        XCTAssertThrowsError(try draft.payload(question: nil, answer: "Changed [1] [2](relative-destination)."))
        XCTAssertThrowsError(try draft.payload(question: nil, answer: "Changed [1] [2] https://example.org/a?token=opaque."))
        XCTAssertThrowsError(try draft.payload(question: nil, answer: draft.answer, excerpts: [1: "Provider-only snippet"]))
        XCTAssertThrowsError(try draft.payload(question: nil, answer: draft.answer, excerpts: [2: "Modified publisher text"]))

        let payload = try draft.payload(question: "Reviewed question", answer: "Redacted middle [2]. Source [1].",
                                        excerpts: [2: "publisher text"])
        XCTAssertEqual(payload.provider, .claude)
        XCTAssertEqual(payload.citations.map(\.number), [1, 2])
        XCTAssertNil(payload.citations[0].excerpt)
        XCTAssertEqual(payload.citations[1].excerpt, "publisher text")
        XCTAssertEqual(payload.question, "Reviewed question")
    }

    func testExtractionAcceptsRepeatedLinksFromTheAppProviderDecoder() throws {
        let response = #"""
        {"stop_reason":"end_turn","content":[
          {"type":"text","text":"Café. First statement.","citations":[
            {"type":"web_search_result_location","title":"First source","url":"https://example.org/source","cited_text":"Provider-only text"}
          ]},
          {"type":"text","text":"Another statement.","citations":[
            {"type":"web_search_result_location","title":"First source","url":"https://example.org/source","cited_text":"Another provider-only excerpt"}
          ]}
        ]}
        """#
        let original = try OnlineAskClient.decode(Data(response.utf8), from: .claude)
        let sources = original.citations.map { OnlineAskSavedSource(citation: $0, resolvedURL: nil, text: nil, note: nil) }
        let entry = OnlineAskSavedAnswer(provider: .claude, question: "A question", answer: original.answer, sources: sources)
        let draft = try XCTUnwrap(NearbyOnlineAnswerDraft(entry))
        XCTAssertEqual(draft.answer, "Café. First statement. [1]\n\nAnother statement. [1]")
        XCTAssertEqual(draft.citations.count, 1)
        XCTAssertNil(draft.citations.first?.publisherText)
    }

    func testRejectsGeminiAndMalformedAmbiguousOrPrivateOriginalLinks() {
        let valid = source("https://publisher.example.org/article", title: "Article")
        let examples: [(OnlineAskProvider, String, [OnlineAskSavedSource])] = [
            (.gemini, "Text. \(anchor(1, valid))", [valid]),
            (.gpt, "No original reference [1]", [valid]),
            (.gpt, "Wrong URL [1](<https://example.org/replaced>)", [valid]),
            (.gpt, "Wrong number \(anchor(2, valid))", [valid]),
            (.gpt, "No angle markers [1](https://publisher.example.org/article)", [valid]),
            (.gpt, "Not rendered ` \(anchor(1, valid))`", [valid]),
            (.gpt, "Unverified duplicate [1]. \(anchor(1, valid))", [valid]),
            (.gpt, "Ambiguous duplicate \(anchor(1, valid))", [valid, valid])
        ]
        for (provider, answer, sources) in examples {
            let entry = OnlineAskSavedAnswer(provider: provider, question: "Question", answer: answer, sources: sources)
            XCTAssertNil(NearbyOnlineAnswerDraft(entry), answer)
        }
        for address in ["https://example.org/reference?id=123", "https://example.org/reference?token=opaque",
                        "https://example.org/reference?utm_token=secret", "https://user:pass@example.org/reference",
                        "http://192.168.1.1/local", "https://t.co/opaque"] {
            let unsafe = source(address, title: "Unsafe")
            let entry = OnlineAskSavedAnswer(provider: .claude, question: "Question", answer: "Text. \(anchor(1, unsafe))",
                                             sources: [unsafe])
            XCTAssertNil(NearbyOnlineAnswerDraft(entry), address)
        }
    }

    func testProviderPayloadValidationAndExistingVersionOnePayloads() throws {
        let old = #"{"schemaVersion":1,"kind":"ask","title":"Old answer","date":12,"answer":"Local answer","citations":[]}"#
        let legacy = try NearbySharedText.decode(Data(old.utf8))
        XCTAssertEqual(legacy.kind, .ask)
        XCTAssertNil(legacy.provider)
        let local = NearbySharedText.Citation(number: 1, title: "Book", origin: "Archive")
        let publisher = NearbySharedText.Citation(number: 1, title: "Article", origin: "Publisher",
                                                   url: URL(string: "https://example.org/source"))
        XCTAssertNil(NearbySharedText(kind: .ask, title: "Incorrect provider", answer: "Text [1]", provider: .gpt))
        XCTAssertNil(NearbySharedText(kind: .onlineAnswer, title: "Missing provider", answer: "Text [1]", citations: [publisher]))
        XCTAssertNil(NearbySharedText(kind: .onlineAnswer, title: "No public URL", answer: "Text [1]", citations: [local],
                                      provider: .gpt))
        XCTAssertNil(NearbySharedText(kind: .onlineAnswer, title: "Duplicate", answer: "Text [1]", citations: [publisher, publisher],
                                      provider: .gpt))
        let badProvider = #"{"schemaVersion":1,"kind":"onlineAnswer","title":"Example","date":12,"answer":"Text [1]","citations":[{"number":1,"title":"Article","origin":"Publisher","url":"https://example.org/source"}],"provider":"gemini"}"#
        XCTAssertThrowsError(try NearbySharedText.decode(Data(badProvider.utf8)))
    }

    private func source(_ address: String, title: String, excerpt: String? = nil, text: String? = nil) -> OnlineAskSavedSource {
        OnlineAskSavedSource(citation: .init(url: URL(string: address)!, title: title, excerpt: excerpt),
                             resolvedURL: nil, text: text, note: nil)
    }

    private func anchor(_ index: Int, _ source: OnlineAskSavedSource) -> String {
        "[\(index)](<\(source.citation.url.absoluteString)>)"
    }
}
