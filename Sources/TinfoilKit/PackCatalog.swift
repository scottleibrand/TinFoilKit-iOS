import Foundation
import ZIMArchive

enum PackCatalog {
    enum Section: String, CaseIterable, Decodable {
        case essentials, topics, extended

        var title: String {
            switch self {
            case .essentials: "Essentials"
            case .topics: "Wikipedia topics"
            case .extended: "Extended library"
            }
        }
    }

    enum Language: String, CaseIterable, Decodable {
        case english = "en"
        case spanish = "es"
        case french = "fr"
        case german = "de"
        case italian = "it"
        case portuguese = "pt"
        case arabic = "ar"
        case chinese = "zh"
        case japanese = "ja"
        case korean = "ko"
        case ukrainian = "uk"

        var title: String {
            switch self {
            case .english: "English"
            case .spanish: "Español"
            case .french: "Français"
            case .german: "Deutsch"
            case .italian: "Italiano"
            case .portuguese: "Português"
            case .arabic: "العربية"
            case .chinese: "中文"
            case .japanese: "日本語"
            case .korean: "한국어"
            case .ukrainian: "Українська"
            }
        }
    }

    enum WikipediaEdition: String, CaseIterable, Decodable {
        case topIntros = "top_mini"
        case topText = "top_nopic"
        case topIllustrated = "top_maxi"
        case completeText = "all_nopic"
        case completeIllustrated = "all_maxi"

        var title: String {
            switch self {
            case .topIntros: "Top articles, introductions"
            case .topText: "Top articles, text only"
            case .topIllustrated: "Top articles, with pictures"
            case .completeText: "Complete Wikipedia, text only"
            case .completeIllustrated: "Complete Wikipedia, with pictures"
            }
        }
    }

    static func wikipediaVariants(for language: Language) -> [WikipediaEdition] {
        WikipediaEdition.allCases.filter { wikipediaPack(for: language, edition: $0) != nil }
    }

    static func wikipediaPack(for language: Language, edition: WikipediaEdition) -> PublishedPack? {
        entries.first { $0.language == language && $0.wikipediaEdition == edition }?.pack
    }

    static func isWikipediaSetupChoice(_ pack: PublishedPack) -> Bool {
        entries.contains { $0.wikipediaEdition != nil && $0.pack == pack }
    }

    enum Preset: CaseIterable {
        case essentials, recommended, all

        var action: String {
            switch self {
            case .essentials: "Download Essentials"
            case .recommended: "Download Recommended"
            case .all: "Download all"
            }
        }
    }

    static func matchingEntries(_ query: String, language: Language?) -> [Entry] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let terms = query.folding(options: options, locale: nil).split { !$0.isLetter && !$0.isNumber }
        guard query.isEmpty || !terms.isEmpty else { return [] }

        return entries.filter { entry in
            guard language == nil || entry.language == language else { return false }
            guard !terms.isEmpty else { return true }
            let fields = [entry.pack.title, entry.detail, entry.wikipediaEdition?.title,
                          entry.language.title, entry.pack.version, entry.section.title]
            let searchable = fields.compactMap { $0 }.joined(separator: "\n").folding(options: options, locale: nil)
            return terms.allSatisfy { searchable.contains($0) }
        }
    }

    static func packs(for preset: Preset, language: Language?) -> [PublishedPack] {
        let selected = entries.filter { entry in
            entry.isDefault && (language == nil || entry.language == language)
                && (preset == .all || (entry.isBulkEligible && (language != nil || entry.requiresLanguageSelection != true)))
        }
        let replaced = Set(selected.compactMap(\.recommendedInsteadOf))
        return selected.filter { entry in
            switch preset {
            case .essentials:
                return entry.section == .essentials
            case .recommended:
                if replaced.contains(entry.pack.id) { return false }
                return entry.section == .essentials || entry.recommendedInsteadOf != nil
                    || entry.pack.id == "ifixit-en-all"
            case .all:
                return true
            }
        }.map(\.pack)
    }

    struct Entry: Identifiable, Decodable {
        let pack: PublishedPack
        let section: Section
        let language: Language
        let isDefault: Bool
        let individualDownloadOnly: Bool?
        let detail: String?
        let termsURL: URL?
        let fallbackMirror: URL?
        let usesPDFDirectory: Bool
        let allowsArchiveSharing: Bool
        let bundledStandardCopy: Bool?
        let recommendedInsteadOf: String?
        let wikipediaEdition: WikipediaEdition?
        let requiresLanguageSelection: Bool?

        var id: String { pack.editionKey }
        var isBulkEligible: Bool { isDefault && individualDownloadOnly != true }
    }

    static let entries: [Entry] = {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if let address = arguments.drop(while: { $0 != "-packProgressFixtureURL" }).dropFirst().first,
           let source = URL(string: address), source.scheme == "https", source.host == "127.0.0.1",
           let port = source.port,
           source.user == nil, source.password == nil, source.query == nil, source.fragment == nil,
           source.lastPathComponent == "sample.zim" {
            // Each ephemeral server gets its own background task and resume checkpoint.
            let pack = PublishedPack(id: "download-test", title: "Download test archive", version: String(port),
                                     source: source, sha256: "5647f05ec18958947d32874eeb788fa396a05d0bab7c1b71f112ceb7e9b31eee",
                                     sizeEstimate: 2_097_152, attribution: "Synthetic simulator fixture")
            return [Entry(pack: pack, section: .essentials, language: .english, isDefault: true,
                          individualDownloadOnly: nil, detail: nil, termsURL: nil, fallbackMirror: nil,
                          usesPDFDirectory: false, allowsArchiveSharing: false, bundledStandardCopy: nil,
                          recommendedInsteadOf: nil, wikipediaEdition: nil, requiresLanguageSelection: nil)]
        }
        #endif
        return (try? bundled.get()) ?? []
    }()

    static func bundledCopy(for pack: PublishedPack, in bundle: Bundle = .main) -> URL? {
        guard entries.contains(where: { $0.pack == pack && $0.bundledStandardCopy == true }) else { return nil }
        return bundle.url(forResource: pack.source.deletingPathExtension().lastPathComponent, withExtension: "zim")
    }

    static func fallbackMirror(for pack: PublishedPack) -> URL? {
        entries.first { $0.pack == pack }?.fallbackMirror
    }

    static var loadError: String? {
        if case let .failure(error) = bundled { return error.localizedDescription }
        return nil
    }

    private static let bundled = Result {
        guard let url = Bundle.main.url(forResource: "PackCatalog", withExtension: "json") else {
            throw CatalogError.missingResource
        }
        return try load(from: url)
    }

    static func load(from url: URL) throws -> [Entry] {
        let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
        let series = Set(entries.map(\.pack.id))
        let defaults = entries.filter(\.isDefault).map(\.pack.id)
        let wikipediaChoices = entries.compactMap { entry in
            entry.wikipediaEdition.map { "\(entry.language.rawValue)-\($0.rawValue)" }
        }
        guard !entries.isEmpty, Set(entries.map(\.id)).count == entries.count,
              Set(defaults) == series, defaults.count == series.count,
              Set(wikipediaChoices).count == wikipediaChoices.count,
              entries.allSatisfy(hasValidMetadata) else {
            throw CatalogError.invalidMetadata
        }
        let choices = Dictionary(uniqueKeysWithValues: entries.filter(\.isDefault).map { ($0.pack.id, $0) })
        let replacements = entries.filter(\.isDefault).compactMap(\.recommendedInsteadOf)
        guard Set(replacements).count == replacements.count, entries.allSatisfy({ entry in
            guard let compact = entry.recommendedInsteadOf else { return true }
            guard let original = choices[compact] else { return false }
            return (!entry.isDefault || entry.isBulkEligible) && entry.section == .extended && original.isBulkEligible
                && original.section == .essentials && original.language == entry.language
        }) else {
            throw CatalogError.invalidMetadata
        }
        return entries
    }

    private static func hasValidMetadata(_ entry: Entry) -> Bool {
        let pack = entry.pack
        let safeFilePart: (String) -> Bool = { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        return safeFilePart(pack.id) && safeFilePart(pack.version)
            && !pack.title.isEmpty && !pack.attribution.isEmpty && pack.sizeEstimate > 0
            && pack.source.scheme == "https" && pack.source.host != nil
            && (entry.bundledStandardCopy != true || (entry.allowsArchiveSharing && pack.source.pathExtension == "zim"))
            && (entry.fallbackMirror.map { validMirror($0, for: pack.source) } ?? true)
            && (entry.wikipediaEdition.map { edition in
                entry.isDefault && pack.source.lastPathComponent ==
                    "wikipedia_\(entry.language.rawValue)_\(edition.rawValue)_\(pack.version).zim"
            } ?? true)
            && pack.sha256.utf8.count == 64 && pack.sha256.utf8.allSatisfy {
                (48...57).contains($0) || (97...102).contains($0)
            }
    }

    private static func validMirror(_ mirror: URL, for primary: URL) -> Bool {
        guard let host = mirror.host?.lowercased(), host != primary.host?.lowercased() else { return false }
        return mirror.scheme == "https" && mirror.user == nil && mirror.password == nil
            && mirror.query == nil && mirror.fragment == nil && mirror.port == nil
            && mirror.lastPathComponent == primary.lastPathComponent && mirror.pathExtension == "zim"
    }

    private enum CatalogError: LocalizedError {
        case missingResource, invalidMetadata

        var errorDescription: String? {
            switch self {
            case .missingResource: "The bundled content pack catalog could not be found."
            case .invalidMetadata: "The bundled content pack catalog has invalid metadata."
            }
        }
    }
}
