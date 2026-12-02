import XCTest
import ZIMArchive
@testable import TinfoilKit

final class LibraryPassagesTests: XCTestCase {
    func testQuotesRequireWholeTopicsAndRetainEvidenceOrder() {
        let supported = "Radio batteries are in the west cabinet. Leave the sealed emergency pack in place."
        let excerpts = ["The radio is by the entrance.", supported, supported,
                        "The spare radio batteries are in the blue box.", "Radio batteries belong in the second box."]
        XCTAssertEqual(LibraryPassages.quoteIndices(for: "Where are the radio batteries?", excerpts: excerpts), [1, 3])
        XCTAssertEqual(LibraryPassages.quoteIndices(for: "Who has the west cabinet key?", excerpts: excerpts), [])
        XCTAssertEqual(LibraryPassages.quoteIndices(for: "Radio", excerpts: excerpts), [])
        XCTAssertEqual(LibraryPassages.quoteIndices(for: "Are spare radio batteries upstairs?", excerpts: excerpts), [])
    }

    func testQuotesMatchSpanishAccentsAndSkipOversizedExcerpts() {
        let matching = "Las baterías de la radio están junto a la puerta."
        let excerpts = [String(repeating: matching, count: 12), "La radio está aquí.", matching]
        XCTAssertEqual(LibraryPassages.quoteIndices(for: "¿Dónde están las baterias de la radio?", excerpts: excerpts), [2])
    }

    private let outageQuestion = "How long does our water system keep working if there is a gridwide power outage?"

    func testUtilityOutageQueriesKeepBothConcepts() {
        let queries = LibraryPassages.queries(for: outageQuestion, suggested: [])
        XCTAssertTrue(queries.contains("water power outage"))
        XCTAssertTrue(queries.contains("water backup power"))
        XCTAssertFalse(queries.contains("water"))
        XCTAssertFalse(queries.contains("outage"))
        XCTAssertTrue(LibraryPassages.SearchIntent("If the whole area loses power, how long does water keep working?").isWaterServiceOutage)
    }

    func testUtilityOutageSearchRequiresRelevantContext() throws {
        let intent = LibraryPassages.SearchIntent(outageQuestion)
        XCTAssertNil(intent.score(match("European power outage", "The electrical grid suffered a power outage."), rank: 0, queryOrder: 0))
        XCTAssertNil(intent.score(match("Deep Lake Water Cooling System", "Toronto uses deep lake water to cool buildings."), rank: 0, queryOrder: 0))
        XCTAssertNil(intent.score(match("Power outage", "Residents filled containers with water before the storm."), rank: 0, queryOrder: 0))

        let direct = match("Preparedness guide", "During a power outage, check notices from your drinking water utility.")
        let titled = match("Water utility guide", "Check the backup power available at your facilities.")
        let directScore = try XCTUnwrap(intent.score(direct, rank: 1, queryOrder: 1))
        let titledScore = try XCTUnwrap(intent.score(titled, rank: 1, queryOrder: 1))
        XCTAssertGreaterThan(directScore, titledScore)
    }

    func testLocalOutageRequiresTheNamedAreaAndQuotesExactSupport() throws {
        let question = "How long will Woodinville’s water supply keep working if the region loses power?"
        let context = try XCTUnwrap(WaterOutageContext(question: question))
        XCTAssertEqual(context.serviceArea, "Woodinville")
        XCTAssertTrue(context.scopedQueries.contains("woodinville water power"))
        let example = "During a power outage, the East Reservoir can maintain water pressure for 2 hours."
        XCTAssertEqual(context.supportedQuote(in: example, title: "Woodinville test fixture"), example)
        XCTAssertNil(context.supportedQuote(in: example, title: "Other town test fixture"))
        XCTAssertNil(context.supportedQuote(in: "Before a power outage, store water for 3 days.",
                                            title: "Woodinville test fixture"))
        XCTAssertFalse(context.relates(example, title: "Oldwoodinville Heights"))
    }

    func testLocalOutageCanUseManuallyEnteredServiceArea() throws {
        XCTAssertNil(WaterOutageContext(question: outageQuestion)?.serviceArea)
        let context = try XCTUnwrap(WaterOutageContext(question: outageQuestion, serviceArea: "North Water District"))
        XCTAssertTrue(context.searchQuestion(outageQuestion).hasPrefix("North Water District"))
        XCTAssertTrue(context.relates("The North Water District published a notice.", title: "Notice"))
        XCTAssertFalse(context.relates("The South Water District published a notice.", title: "Notice"))
    }

    func testAnOutageQuestionWithoutServiceIntentKeepsOrdinarySearch() throws {
        let intent = LibraryPassages.SearchIntent("How much drinking water should I store for a blackout?")
        XCTAssertFalse(intent.isWaterServiceOutage)
        XCTAssertNotNil(intent.score(match("Emergency water storage", "Store drinking water in clean containers."), rank: 0, queryOrder: 0))
        let ordinary = LibraryPassages.queries(for: "What is anthropogenic climate change?", suggested: [])
        XCTAssertTrue(ordinary.contains("anthropogenic climate change"))
    }

    func testSpanishQuestionKeepsUsefulNeighboringSearchTerms() {
        let question = "¿Qué medidas se pueden tomar para prevenir la erosión costera durante una tormenta?"
        let queries = LibraryPassages.queries(for: question, suggested: ["erosion costera", "erosión costera"])
        XCTAssertTrue(queries.contains("prevenir erosión"))
        XCTAssertTrue(queries.contains("costera tormenta"))
        XCTAssertEqual(queries.filter { $0 == "erosión costera" || $0 == "erosion costera" }.count, 1)
        XCTAssertFalse(queries.contains("pueden"))
        let informal = LibraryPassages.queries(for: "como funciona la energia solar durante el invierno", suggested: [])
        XCTAssertTrue(informal.contains("energia solar"))
    }

    func testSpanishRelevanceFoldsDiacriticsAndIgnoresQuestionWords() throws {
        let intent = LibraryPassages.SearchIntent("¿Qué causa la erosión costera?")
        let relevant = match("Erosion costera", "Las olas desgastan la costa.")
        let general = match("Qué es la costa", "La costa separa la tierra y el mar.")
        let relevantScore = try XCTUnwrap(intent.score(relevant, rank: 4, queryOrder: 0))
        let generalScore = try XCTUnwrap(intent.score(general, rank: 0, queryOrder: 0))
        XCTAssertGreaterThan(relevantScore, generalScore)
    }

    func testSpecificSuggestedTermsCanOutrankWeakLiteralMatches() throws {
        let question = "Which countertop filters stop parasites?"
        let queries = LibraryPassages.queries(for: question, suggested: [
            "porous ceramic protozoa", "this is a much longer generated sentence", "ceramic protozoa porous"
        ])
        XCTAssertEqual(queries.first, "porous ceramic protozoa")
        XCTAssertTrue(queries.contains("countertop filters"))
        XCTAssertFalse(queries.contains("ceramic protozoa porous"))

        let intent = LibraryPassages.SearchIntent(question)
        let relevant = match("Emergency water treatment", "Porous ceramic catches protozoa.")
        let weak = match("Countertop installation", "Measure the clearance before installing.")
        let relatedTerms: Set<String> = ["porous", "ceramic", "protozoa"]
        let relevantScore = try XCTUnwrap(intent.score(relevant, rank: 1, queryOrder: 0, relatedTerms: relatedTerms))
        let weakScore = try XCTUnwrap(intent.score(weak, rank: 0, queryOrder: 4))
        XCTAssertGreaterThan(relevantScore, weakScore)
        XCTAssertEqual(intent.score(weak, rank: 0, queryOrder: 4, relatedTerms: relatedTerms), weakScore)
    }

    private func match(_ title: String, _ excerpt: String) -> ArticleIndex.Match {
        ArticleIndex.Match(path: title, title: title, excerpt: excerpt, rank: -1)
    }
}
