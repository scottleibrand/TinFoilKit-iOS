import Foundation
import XCTest
@testable import TinfoilKit

final class WikipediaSetupCatalogTests: XCTestCase {
    func testOnlyPinnedVariantsAreOfferedForEachLanguage() throws {
        XCTAssertEqual(PackCatalog.wikipediaVariants(for: .english),
                       [.topIntros, .topText, .topIllustrated, .completeText, .completeIllustrated])
        XCTAssertEqual(PackCatalog.wikipediaPack(for: .english, edition: .topIntros)?.id, "wikipedia-en-top-mini")
        XCTAssertEqual(PackCatalog.wikipediaPack(for: .english, edition: .topText)?.id, "wikipedia-en-top-nopic")
        XCTAssertEqual(PackCatalog.wikipediaPack(for: .english, edition: .topIllustrated)?.id, "wikipedia-en-top-maxi")
        XCTAssertEqual(PackCatalog.wikipediaPack(for: .english, edition: .completeText)?.id, "wikipedia-en-all-nopic")
        XCTAssertEqual(PackCatalog.wikipediaPack(for: .english, edition: .completeIllustrated)?.id, "wikipedia-en-all-maxi")

        for language in PackCatalog.Language.allCases where language != .english {
            XCTAssertEqual(PackCatalog.wikipediaVariants(for: language), [.topIntros, .topText])
            let compact = try XCTUnwrap(PackCatalog.wikipediaPack(for: language, edition: .topIntros))
            let text = try XCTUnwrap(PackCatalog.wikipediaPack(for: language, edition: .topText))
            XCTAssertEqual(compact.id, "wikipedia-\(language.rawValue)-top-mini")
            XCTAssertEqual(text.id, "wikipedia-\(language.rawValue)-top-nopic")
            XCTAssertLessThan(compact.sizeEstimate, text.sizeEstimate)
            XCTAssertTrue(PackCatalog.isWikipediaSetupChoice(compact))
            XCTAssertTrue(PackCatalog.isWikipediaSetupChoice(text))
        }
    }

    func testAdditionalLanguagesRequireExplicitSelectionInCompactPresets() {
        let additional: [PackCatalog.Language] = [.arabic, .chinese, .japanese, .korean, .ukrainian]
        let essentials = Set(PackCatalog.packs(for: .essentials, language: nil).map(\.id))
        let recommended = Set(PackCatalog.packs(for: .recommended, language: nil).map(\.id))
        let all = Set(PackCatalog.packs(for: .all, language: nil).map(\.id))
        for language in additional {
            let compact = "wikipedia-\(language.rawValue)-top-mini"
            let text = "wikipedia-\(language.rawValue)-top-nopic"
            XCTAssertFalse(essentials.contains(compact))
            XCTAssertFalse(recommended.contains(text))
            XCTAssertTrue(all.contains(compact))
            XCTAssertTrue(all.contains(text))
        }
    }

    func testSimpleEnglishTopicsAndEarlierEditionsAreNotSetupChoices() throws {
        let ids = ["wikipedia-en-simple-mini", "wikipedia-en-climate-change", "wikipedia-en-chemistry"]
        for id in ids {
            let entry = try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == id })
            XCTAssertFalse(PackCatalog.isWikipediaSetupChoice(entry.pack))
        }
        let older = try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == "wikipedia-es-top-mini" && !$0.isDefault })
        XCTAssertFalse(PackCatalog.isWikipediaSetupChoice(older.pack))
        XCTAssertNotEqual(PackCatalog.wikipediaPack(for: .spanish, edition: .topIntros), older.pack)
    }

    func testCatalogRejectsTagForUnrelatedArchive() throws {
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "PackCatalog", withExtension: "json"))
        let original = try Data(contentsOf: catalog)
        var entries = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [[String: Any]])
        let index = try XCTUnwrap(entries.firstIndex { entry in
            let pack = entry["pack"] as? [String: Any]
            return pack?["id"] as? String == "wikipedia-en-simple-mini"
        })
        entries[index]["wikipediaEdition"] = "top_mini"
        let modified = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: modified) }
        try JSONSerialization.data(withJSONObject: entries).write(to: modified)
        XCTAssertThrowsError(try PackCatalog.load(from: modified))
    }
}
