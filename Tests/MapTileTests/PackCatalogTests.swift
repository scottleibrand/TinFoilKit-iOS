import CryptoKit
import Foundation
import ZIMArchive
import XCTest
@testable import TinfoilKit

final class PackCatalogTests: XCTestCase {
    func testLocalCatalogSearchMatchesAcrossFieldsAndRespectsLanguage() {
        XCTAssertEqual(PackCatalog.matchingEntries("Ｒｅｐａｉｒ, bícYcle\n2026-10", language: nil).map(\.pack.id),
                       ["bicycles-stackexchange-en"])
        XCTAssertTrue(PackCatalog.matchingEntries("bicycle", language: .spanish).isEmpty)
        XCTAssertTrue(PackCatalog.matchingEntries("component compatibility", language: nil)
            .contains { $0.pack.id == "bicycles-stackexchange-en" })
        XCTAssertTrue(PackCatalog.matchingEntries("espanol wikipedia", language: nil).allSatisfy { $0.language == .spanish })
        XCTAssertFalse(PackCatalog.matchingEntries("espanol wikipedia", language: nil).isEmpty)
    }

    func testLocalCatalogSearchPreservesEditionOrderAndHandlesEmptyQueries() {
        let editions = PackCatalog.entries.filter { $0.pack.id == "wikipedia-en-simple-mini" }
        XCTAssertTrue(editions.contains { !$0.isDefault })
        XCTAssertEqual(PackCatalog.matchingEntries("simple english wikipedia", language: .english).map(\.id),
                       editions.map(\.id))
        XCTAssertEqual(PackCatalog.matchingEntries("simple wikipedia 2026-06", language: .english).map(\.id),
                       editions.filter { $0.pack.version == "2026-06" }.map(\.id))
        XCTAssertEqual(PackCatalog.matchingEntries(" \t\n", language: nil).map(\.id), PackCatalog.entries.map(\.id))
        XCTAssertTrue(PackCatalog.matchingEntries(" !?\u{0000}", language: nil).isEmpty)
    }

    func testLibraryPresetsRespectLanguageAndBulkEligibility() {
        let essentials = PackCatalog.packs(for: .essentials, language: .english).map(\.id)
        let recommended = PackCatalog.packs(for: .recommended, language: .english).map(\.id)
        let all = PackCatalog.packs(for: .all, language: nil).map(\.id)
        XCTAssertTrue(essentials.contains("wikipedia-en-simple-mini"))
        XCTAssertFalse(recommended.contains("wikipedia-en-simple-mini"))
        XCTAssertTrue(recommended.contains("wikipedia-en-top-nopic"))
        XCTAssertTrue(recommended.contains("ifixit-en-all"))
        XCTAssertTrue(all.contains("wikipedia-en-all-maxi"))
        XCTAssertTrue(all.contains("wikipedia-en-all-nopic"))
        XCTAssertEqual(Set(all).count, all.count)
        for language in PackCatalog.Language.allCases where language != .english {
            let compact = "wikipedia-\(language.rawValue)-top-mini"
            let fullText = "wikipedia-\(language.rawValue)-top-nopic"
            XCTAssertEqual(PackCatalog.packs(for: .essentials, language: language).map(\.id), [compact])
            XCTAssertEqual(PackCatalog.packs(for: .recommended, language: language).map(\.id), [fullText])
            XCTAssertEqual(Set(PackCatalog.packs(for: .all, language: language).map(\.id)), [compact, fullText])
        }
    }

    @MainActor
    func testNearbyPinsExactApprovedBookEditionsAndStandardBundlesTheStarter() async throws {
        let permitted = PackCatalog.entries.filter(\.allowsArchiveSharing)
        XCTAssertEqual(Set(permitted.map(\.pack.id)), ["tinfoil-kit-offline-starter", "nws-weather-safety"])
        let entry = try XCTUnwrap(permitted.first { $0.pack.id == "tinfoil-kit-offline-starter" })
        let weather = try XCTUnwrap(permitted.first { $0.pack.id == "nws-weather-safety" })
        XCTAssertFalse(entry.isBulkEligible)
        XCTAssertTrue(weather.isBulkEligible)
        XCTAssertTrue(PackCatalog.packs(for: .essentials, language: .english).contains(weather.pack))
        XCTAssertNil(PackCatalog.bundledCopy(for: weather.pack))
        let catalog = NearbyArchiveCatalog(downloads: .shared)
        let pin = try XCTUnwrap(catalog.pins.first { $0.id == entry.pack.editionKey })
        let weatherPin = try XCTUnwrap(catalog.pins.first { $0.id == weather.pack.editionKey })
        XCTAssertEqual(catalog.pins.count, 2)
        XCTAssertEqual(pin.sha256, entry.pack.sha256)
        XCTAssertEqual(weatherPin.sha256, "e567d500a11a34729ee003790103e69ba4ea2fd8edde1340509a2b2a8e5569bc")
        XCTAssertEqual(weatherPin.byteCount, 524_313)
        XCTAssertEqual(weather.termsURL?.absoluteString, "https://www.weather.gov/disclaimer")

        if Bundle.main.object(forInfoDictionaryKey: "TFKLightweightProfile") as? Bool == true {
            XCTAssertNil(PackCatalog.bundledCopy(for: entry.pack))
        } else {
            let file = try XCTUnwrap(PackCatalog.bundledCopy(for: entry.pack))
            let offered = await catalog.source(pin)
            XCTAssertEqual(offered, file)
            let bytes = try Data(contentsOf: file)
            XCTAssertEqual(Int64(bytes.count), entry.pack.sizeEstimate)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, entry.pack.sha256)
            let archive = try ZIMArchive(fileURL: file)
            XCTAssertEqual(archive.title, entry.pack.title)
            XCTAssertTrue(String(decoding: try archive.resource(at: "license.html").data, as: UTF8.self)
                .contains("MIT License"))
        }
    }

    @MainActor
    func testHouseholdSharesOnlySelectedMITStarterChaptersWithLicense() async throws {
        guard Bundle.main.object(forInfoDictionaryKey: "TFKLightweightProfile") as? Bool != true else {
            throw XCTSkip("The standard profile bundles the starter edition.")
        }
        let chapters = await HouseholdShareView.starterReferences()
        XCTAssertEqual(chapters.map(\.id), ["offline-starter-earthquake-safety", "offline-starter-prepare-offline"])
        XCTAssertTrue(chapters.allSatisfy { $0.text.contains("MIT License") })
        let selected = try XCTUnwrap(chapters.first)
        let page = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: [selected])
        let html = String(decoding: page.body, as: UTF8.self)
        XCTAssertTrue(html.contains(selected.title))
        XCTAssertTrue(html.contains("data-reference-passage>If the ground is shaking"))
        XCTAssertTrue(html.contains("https://www.cdc.gov/earthquakes/safety/stay-safe-after-an-earthquake.html"))
        XCTAssertFalse(html.contains("data-reference-passage>License and credits"))
        XCTAssertFalse(html.contains("offline-starter-prepare-offline"))
    }

    @MainActor
    func testHouseholdSharesSelectedWeatherGuidanceAndKeepsSourceTextOutOfQuotes() async throws {
        let installed = try await InstalledLibrary.standard.archives()
        guard installed.contains(where: { $0.pack?.id == "nws-weather-safety" }) else {
            throw XCTSkip("Install the published Weather Safety book in the dedicated simulator.")
        }
        let chapters = await HouseholdShareView.weatherReferences()
        XCTAssertEqual(chapters.count, 9)
        let selected = try XCTUnwrap(chapters.first { $0.id == "nws-weather-safety-tsunami" })
        XCTAssertEqual(selected.quoteParagraphs, Set(1...3))
        let page = HouseholdSharePage(snapshot: HouseholdSnapshot(), publicReferences: [selected])
        let html = String(decoding: page.body, as: UTF8.self)
        XCTAssertTrue(html.contains("data-reference-passage>Near the coast"))
        XCTAssertEqual(html.components(separatedBy: "https://www.weather.gov/safety/tsunami-during").count, 2)
        XCTAssertTrue(html.contains("MIT"))
        XCTAssertFalse(html.contains("data-reference-passage>https://"))
        XCTAssertFalse(html.contains("Flood and flash flood safety"))
        XCTAssertFalse(page.contentSecurityPolicy.contains("connect-src"))
    }

    @MainActor
    func testHouseholdWeatherBookOpensAndFindsThePublishedCountyRecord() async throws {
        let installed = try await InstalledLibrary.standard.archives()
        guard installed.contains(where: { $0.pack?.id == "nws-weather-safety" }) else {
            throw XCTSkip("Install the published Weather Safety book in the dedicated simulator.")
        }
        let prepared = await HouseholdGuestBookReader.prepare()
        let book = try XCTUnwrap(prepared)
        let home = try XCTUnwrap(book.response(for: "book=index.html"))
        XCTAssertTrue(String(decoding: home, as: UTF8.self).contains("?book=radio-index.html"))
        let search = try XCTUnwrap(book.response(for: "book-search=KHB60+053033"))
        let results = String(decoding: search, as: UTF8.self)
        XCTAssertTrue(results.contains("?book=radio-wa-53033.html"))
        let county = try XCTUnwrap(book.response(for: "book=radio-wa-53033.html"))
        let html = String(decoding: county, as: UTF8.self)
        XCTAssertTrue(html.contains("KHB60"))
        XCTAssertTrue(html.contains("162.550"))
        XCTAssertTrue(html.contains("053033"))
        XCTAssertTrue(html.contains("https://www.weather.gov/dsb/county_coverage?State=WA"))
        XCTAssertFalse(html.contains("<script"))
        XCTAssertNil(book.response(for: "book=../index.html"))
        let host = HouseholdHostAnswer(references: [], books: [book]) { _, passages in
            XCTAssertTrue(passages.first?.excerpt.contains("KHB60") == true)
            XCTAssertTrue(passages.first?.excerpt.contains("053033") == true)
            return "The directory lists KHB60 [1]."
        }
        let answer = await host.respond(to: "What serves 053033?")
        XCTAssertEqual(answer.citations?.first?.bookPath, "radio-wa-53033.html")
        XCTAssertNil(answer.citations?.first?.anchor)
    }

    @MainActor
    func testHouseholdOfflineStarterBookRendersSearchAndExactCitations() throws {
        let entry = try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == "tinfoil-kit-offline-starter" })
        guard let file = PackCatalog.bundledCopy(for: entry.pack) else {
            throw XCTSkip("The standard profile bundles the starter edition.")
        }
        let pin = try XCTUnwrap(NearbyPublicManifest(id: entry.pack.editionKey,
                                                    byteCount: Int(entry.pack.sizeEstimate), sha256: entry.pack.sha256))
        let book = try XCTUnwrap(HouseholdGuestBookReader.prepareStarter(file: file, pin: pin, title: entry.pack.title))
        XCTAssertEqual(book.id, "offline-starter")
        let home = String(decoding: try XCTUnwrap(book.render("index.html")), as: UTF8.self)
        XCTAssertTrue(home.contains("?book-id=offline-starter&amp;book=earthquake-safety.html"))
        XCTAssertTrue(home.contains("?book-id=offline-starter&amp;book=license.html"))
        XCTAssertTrue(home.contains("name=\"book-id\" type=\"hidden\" value=\"offline-starter\""))
        let results = String(decoding: book.search("aftershocks"), as: UTF8.self)
        XCTAssertTrue(results.contains("?book-id=offline-starter&amp;book=earthquake-safety.html"))
        let chapter = String(decoding: try XCTUnwrap(book.render("earthquake-safety.html")), as: UTF8.self)
        XCTAssertTrue(chapter.contains("drop, cover and hold on"))
        XCTAssertTrue(chapter.contains("https://www.ready.gov/"))
        XCTAssertFalse(chapter.contains("<script"))
        let credits = String(decoding: try XCTUnwrap(book.render("license.html")), as: UTF8.self)
        XCTAssertTrue(credits.contains("MIT License"))
        XCTAssertNil(book.render("../index.html"))
        let answer = try XCTUnwrap(book.answerPassages(["earthquake", "aftershocks"]).first)
        XCTAssertTrue(answer.excerpt.contains("aftershocks"))
        guard case .bookPage(let path, let bookID) = answer.location else {
            return XCTFail("Expected an offline book citation.")
        }
        XCTAssertEqual(path, "earthquake-safety.html")
        XCTAssertEqual(bookID, "offline-starter")
    }

    @MainActor
    func testWebReaderReadsExactRangesFromTheUncompressedStarter() async throws {
        let entry = try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == "tinfoil-kit-offline-starter" })
        guard let file = PackCatalog.bundledCopy(for: entry.pack) else {
            throw XCTSkip("The standard profile bundles the starter edition.")
        }
        let path = "earthquake-safety.html"
        let reader = ArchiveReader(file: file)
        let url = try XCTUnwrap(ArchiveWebAddress.url(for: path))
        let resource = try await reader.webResource(for: url)
        guard case let .direct(_, info) = resource else {
            return XCTFail("The starter is expected to open as a direct resource.")
        }
        XCTAssertEqual(info.mimeType, "text/html")
        let all = try await reader.resource(at: path)
        XCTAssertEqual(info.byteCount, all.data.count)
        let tail = try await reader.webResourceBytes(resource, offset: info.byteCount - 16, count: 16)
        XCTAssertEqual(tail, Data(all.data.suffix(16)))
        do {
            _ = try await reader.webResourceBytes(resource, offset: info.byteCount, count: 1)
            XCTFail("A read beyond the resource must fail.")
        } catch {}
    }

    func testReadyGovIsAnIndividualArchiveWithExactPublisherPin() throws {
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "PackCatalog", withExtension: "json"))
        let entries = try PackCatalog.load(from: catalog)
        let ready = try XCTUnwrap(entries.first { $0.pack.id == "ready-gov-en-all" })
        XCTAssertEqual(ready.pack.source.lastPathComponent, "ready.gov_en_all_2026-10.zim")
        XCTAssertEqual(ready.pack.sha256, "c88ce03db2a6dd855c1075d87abb6dceac678718e0dd3fa7912009469b9ca225")
        XCTAssertEqual(ready.pack.sizeEstimate, 2_063_895_408)
        XCTAssertEqual(ready.section, .extended)
        XCTAssertTrue(ready.isDefault)
        XCTAssertFalse(ready.isBulkEligible)
        XCTAssertFalse(ready.usesPDFDirectory)
        XCTAssertFalse(ready.allowsArchiveSharing)
    }

    func testDesktopExtendedEditionsArePinnedAndKeepTheirPublisherTerms() throws {
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "PackCatalog", withExtension: "json"))
        let entries = try PackCatalog.load(from: catalog)
        let editions: [(id: String, path: String, bytes: Int64, sha256: String)] = [
            ("ham-stackexchange-en", "stack_exchange/ham.stackexchange.com_en_all_2026-10",
             77_108_284, "cb8a0cd7ae0078279ace1cd2a05e60505aa2494c29e82dac1942bf4cd54fcf9c"),
            ("outdoors-stackexchange-en", "stack_exchange/outdoors.stackexchange.com_en_all_2026-10",
             141_820_374, "73752057bd2253af6cf80c69caf0def158bcf378188f0fbc7ab8ed07bbbe9bc5"),
            ("diy-stackexchange-en", "stack_exchange/diy.stackexchange.com_en_all_2026-10",
             2_086_024_326, "df795a094698282164ddee422814f88bf84841a2413c89ac23401efd71f22731"),
            ("energypedia-en-all-nopic", "other/energypedia_en_all_nopic_2026-06",
             722_590_405, "f1b2cf0afde2927eab9acd2b6365144eae35986894c2a8eac7071045fd01d295"),
            ("cd3wd-project-en", "zimit/cd3wdproject.org_en_all_2026-11",
             572_637_480, "17043a699b43dac79b8a3887c99e67cc754d97cfa8df887c2a746bd0c64ed53c"),
            ("cdc-travelers-health-en", "zimit/wwwnc.cdc.gov_en_all_2024-11",
             178_326_622, "45c1c8d79a38a814098be41044a42d4ac7cc3dfa5cdfe398e9974e08d80591dc"),
            ("medlineplus-en", "zimit/medlineplus.gov_en_all_2025-01",
             1_944_841_111, "3ce8933e8b249cf685f5f108e8f10d9a7e3becb2ee4e91f3aedb5b0cf4d2e596"),
            ("gardening-stackexchange-en", "stack_exchange/gardening.stackexchange.com_en_all_2026-10",
             933_097_375, "8079b77ba40d830c31cdfa0e3f43a100e9d9488d856b10ffb3aca4e829594e6e"),
            ("cooking-stackexchange-en", "stack_exchange/cooking.stackexchange.com_en_all_2026-10",
             238_098_128, "b5dc3a79b681be1afea32dd65e837c604e7dd7072f51622414a7a1d61fc52541"),
            ("electronics-stackexchange-en", "stack_exchange/electronics.stackexchange.com_en_all_2026-10",
             4_261_397_539, "b28e58b24ed55c602265729b34b0c6cc4e12228e6fe2f55df5b5e9eae169b266"),
            ("mechanics-stackexchange-en", "stack_exchange/mechanics.stackexchange.com_en_all_2026-10",
             341_672_133, "3b8790dcde480f466d0d55fae23941cdb1f06ff464a77168f27110f98d8eb923"),
            ("bicycles-stackexchange-en", "stack_exchange/bicycles.stackexchange.com_en_all_2026-10",
             499_254_876, "151c3966c4db62245e6b070d1e61a68501d205655bc3f9a56fe74ab59f0bd1d8"),
            ("sustainability-stackexchange-en", "stack_exchange/sustainability.stackexchange.com_en_all_2026-10",
             27_687_333, "1516f252827b1409b7b55c1a44671e7e59b857bf2bb3732f3af62c996e40412f"),
            ("wiktionary-en-all-nopic", "wiktionary/wiktionary_en_all_nopic_2026-11",
             14_847_562_421, "a2909d79f62ae05b644310566d68e766100fe7cdd5a061b0e4f2a585c853b8fb"),
            ("wikibooks-en-all-maxi", "wikibooks/wikibooks_en_all_maxi_2026-10",
             4_739_739_728, "835014cde2c385f80a6388847fb8962429966a3a64a03b58552f1684cc83e7c8"),
            ("wikivoyage-en-all-maxi", "wikivoyage/wikivoyage_en_all_maxi_2026-09",
             1_071_168_673, "ebaf235b4f95aa7f8666e0a613578577569eb6c81562ebcf397a7ba52173c848"),
            ("wikiversity-en-all-maxi", "wikiversity/wikiversity_en_all_maxi_2026-11",
             2_110_167_855, "745bb4de7abb255fa31520cf2be0ca558b57d85419d63b142ec370a97e4a7735"),
            ("libretexts-en-med", "libretexts/libretexts.org_en_med_2025-01",
             1_192_567_339, "1def4fb3c76d347cfd2af9eabd8f8edefd24086cc17b476130f710214a5bbc1e"),
            ("libretexts-en-bio", "libretexts/libretexts.org_en_bio_2025-01",
             2_240_946_728, "aa914c19a690429b5d41ccbc91ba8cf7bc2980211b998c8a4a82ef3a21375321"),
            ("libretexts-en-chem", "libretexts/libretexts.org_en_chem_2025-01",
             2_182_916_266, "83ba2fbfe36d72abe919661de5548103bb6674749bc26531cd61f83d8a825764"),
            ("libretexts-en-eng", "libretexts/libretexts.org_en_eng_2025-01",
             678_394_631, "3d4b25d03082172f4793625163b366a7d21655a5f8868d0758a9c3649ce9d5c2"),
            ("libretexts-en-phys", "libretexts/libretexts.org_en_phys_2026-01",
             559_554_453, "ace498581e085093cc86383439342d9ff5a4604bd87f6b82448c019e1264830f"),
            ("libretexts-en-geo", "libretexts/libretexts.org_en_geo_2026-01",
             1_188_116_861, "ffceff9d0d14dbd2e154c6734658257daf301bde18962ee0d87aa1dd0d5cfaef"),
            ("libretexts-en-math", "libretexts/libretexts.org_en_math_2026-01",
             830_646_230, "7a07f9a4c7ad1ca51c300d573bc74df27a5556f7c4c6fe9407bc337ad9b7b4c8")
        ]

        let essentials = Set(PackCatalog.packs(for: .essentials, language: .english).map(\.id))
        let recommended = Set(PackCatalog.packs(for: .recommended, language: .english).map(\.id))
        let all = Set(PackCatalog.packs(for: .all, language: .english).map(\.id))
        for edition in editions {
            let entry = try XCTUnwrap(entries.first { $0.pack.id == edition.id })
            XCTAssertEqual(entry.pack.source.path, "/zim/\(edition.path).zim")
            if entry.pack.source.host != "download.kiwix.org" {
                XCTAssertEqual(entry.pack.source.host, "mirror.download.kiwix.org")
                let fallback = try XCTUnwrap(entry.fallbackMirror)
                let fallbackHost = edition.path.hasPrefix("stack_exchange/") ? "download.kiwix.org" : "ftp.fau.de"
                XCTAssertEqual(fallback.host, fallbackHost)
                XCTAssertEqual(fallback.lastPathComponent, entry.pack.source.lastPathComponent)
            }
            XCTAssertEqual(entry.pack.sizeEstimate, edition.bytes)
            XCTAssertEqual(entry.pack.sha256, edition.sha256)
            XCTAssertEqual(entry.section, .extended)
            XCTAssertEqual(entry.language, .english)
            XCTAssertEqual(entry.termsURL?.scheme, "https")
            XCTAssertTrue(entry.isDefault)
            XCTAssertFalse(entry.isBulkEligible)
            XCTAssertFalse(entry.allowsArchiveSharing)
            XCTAssertFalse(essentials.contains(edition.id))
            XCTAssertFalse(recommended.contains(edition.id))
            XCTAssertTrue(all.contains(edition.id))
            XCTAssertNil(PackCatalog.bundledCopy(for: entry.pack))
        }
    }

    func testCompleteEnglishWikipediaIsCurrentAndIndividualOnly() throws {
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "PackCatalog", withExtension: "json"))
        let entries = try PackCatalog.load(from: catalog)
        let completeEditions: [String: Int64] = [
            "wikipedia-en-all-maxi": 127_418_087_648,
            "wikipedia-en-all-nopic": 52_690_706_555
        ]
        for (id, size) in completeEditions {
            let edition = try XCTUnwrap(entries.first { $0.pack.id == id })
            XCTAssertEqual(edition.pack.sizeEstimate, size)
            XCTAssertTrue(edition.isDefault)
            XCTAssertFalse(edition.isBulkEligible)
            XCTAssertFalse(edition.allowsArchiveSharing)
        }

        let highlights = try XCTUnwrap(entries.first { $0.pack.id == "wikipedia-en-top-nopic" })
        XCTAssertTrue(highlights.isBulkEligible)
        XCTAssertTrue(entries.filter { !$0.isDefault }.allSatisfy { !$0.isBulkEligible })
    }

    func testWikiMedIsCurrentAndIndividualOnly() throws {
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "PackCatalog", withExtension: "json"))
        let entries = try PackCatalog.load(from: catalog)
        let wikiMed = try XCTUnwrap(entries.first { $0.pack.id == "mdwiki-en-all-maxi" })
        XCTAssertEqual(wikiMed.pack.sizeEstimate, 2_302_838_768)
        XCTAssertEqual(wikiMed.section, .extended)
        XCTAssertEqual(wikiMed.language, .english)
        XCTAssertTrue(wikiMed.isDefault)
        XCTAssertFalse(wikiMed.isBulkEligible)
        XCTAssertFalse(wikiMed.usesPDFDirectory)
        XCTAssertFalse(wikiMed.allowsArchiveSharing)
    }

    func testDesktopStarterEditionsArePinnedAndEligibleForEssentials() throws {
        let catalog = try XCTUnwrap(Bundle.main.url(forResource: "PackCatalog", withExtension: "json"))
        let entries = try PackCatalog.load(from: catalog)
        let editions: [String: (version: String, bytes: Int64)] = [
            "zimgit-post-disaster-en": ("2024-05", 644_665_513),
            "zimgit-food-preparation-en": ("2025-04", 97_822_565),
            "zimgit-knots-en": ("2024-08", 27_945_133),
            "fas-military-medicine-en": ("2026-10", 64_986_090)
        ]
        for (id, edition) in editions {
            let entry = try XCTUnwrap(entries.first { $0.pack.id == id })
            XCTAssertEqual(entry.pack.version, edition.version)
            XCTAssertEqual(entry.pack.sizeEstimate, edition.bytes)
            XCTAssertEqual(entry.section, .essentials)
            XCTAssertEqual(entry.language, .english)
            XCTAssertTrue(entry.isBulkEligible)
            XCTAssertTrue(entry.usesPDFDirectory)
            XCTAssertFalse(entry.allowsArchiveSharing)
        }

        let climate = try XCTUnwrap(entries.first { $0.pack.id == "wikipedia-en-climate-change" })
        XCTAssertEqual(climate.pack.sizeEstimate, 12_143_778)
    }
}
