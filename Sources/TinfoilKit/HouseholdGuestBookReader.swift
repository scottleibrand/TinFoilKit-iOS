import CryptoKit
import Foundation
import SwiftSoup
import ZIMArchive

/// Opens only reviewed, verified editions as read-only books for guests.
enum HouseholdGuestBookReader {
    private static let maximumPageBytes = 65_536
    private static let maximumEntries: UInt32 = 4_000
    private static let allowedTags: Set<String> = ["h1", "h2", "p", "ul", "li", "strong", "pre"]

    private enum Edition: Sendable {
        case weather, starter

        var id: String { self == .weather ? "weather" : "offline-starter" }
        var packID: String { self == .weather ? "nws-weather-safety" : "tinfoil-kit-offline-starter" }
        var creditsPath: String { self == .weather ? "credits.html" : "license.html" }
        var maximumArchiveBytes: Int { self == .weather ? 1_048_576 : 131_072 }
        var searchTitle: String { self == .weather ? "Search weather references" : "Search Offline Starter" }
        var searchPrompt: String {
            self == .weather ? "Enter a county, alert code, or topic." : "Enter a preparedness topic."
        }
        var additionalSourceHosts: Set<String> { self == .starter ? ["www.ready.gov", "www.fema.gov"] : [] }
    }

    @MainActor
    static func prepare() async -> HouseholdShareBook? {
        await prepare(.weather)
    }

    @MainActor
    static func prepareStarter() async -> HouseholdShareBook? {
        await prepare(.starter)
    }

    @MainActor
    private static func prepare(_ edition: Edition) async -> HouseholdShareBook? {
        guard let entry = PackCatalog.entries.first(where: {
            $0.pack.id == edition.packID && $0.isDefault && $0.allowsArchiveSharing
        }) else { return nil }
        let catalog = NearbyArchiveCatalog(downloads: .shared)
        guard let pin = catalog.pins.first(where: { $0.id == entry.pack.editionKey }),
              let file = await catalog.source(pin), !Task.isCancelled else { return nil }
        let title = entry.pack.title
        let task = Task.detached(priority: .userInitiated) {
            prepare(file: file, pin: pin, title: title, edition: edition)
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    static func prepare(file: URL, pin: NearbyPublicManifest, title: String) -> HouseholdShareBook? {
        prepare(file: file, pin: pin, title: title, edition: .weather)
    }

    static func prepareStarter(file: URL, pin: NearbyPublicManifest, title: String) -> HouseholdShareBook? {
        prepare(file: file, pin: pin, title: title, edition: .starter)
    }

    private static func prepare(file: URL, pin: NearbyPublicManifest, title: String, edition: Edition) -> HouseholdShareBook? {
        guard !Task.isCancelled, pin.byteCount <= edition.maximumArchiveBytes,
              let input = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? input.close() }
        guard let data = try? input.read(upToCount: pin.byteCount + 1), data.count == pin.byteCount,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == pin.sha256,
              let snapshot = try? Snapshot(data: data) else { return nil }
        guard let entries = try? searchEntries(from: snapshot, edition: edition),
              !entries.isEmpty, !Task.isCancelled else { return nil }
        return HouseholdShareBook(id: edition.id, title: title, render: { path in
            render(path: path, from: snapshot, edition: edition)
        }, search: { query in
            search(query: query, entries: entries, edition: edition)
        }, matches: { query in
            matches(for: HouseholdHostAnswer.words(query), entries: entries)
        }, answerPassages: { terms in
            answerPassages(for: terms, entries: entries, edition: edition)
        })
    }

    private static func render(path: String, from snapshot: Snapshot, edition: Edition) -> Data? {
        guard HouseholdShareBook.isPagePath(path), let archive = try? ZIMArchive(fileURL: snapshot.file),
              let resource = try? archive.resource(at: path), resource.path == path,
              let main = try? mainContent(of: resource) else { return nil }
        let content = main.getChildNodes().map { render($0, depth: 0, edition: edition) }.joined()
        return page(title: resource.title, content: content, edition: edition)
    }

    private struct SearchEntry: Sendable {
        let path: String
        let title: String
        let excerpt: String
        let titleWords: Set<String>
        let words: Set<String>
        let answerSections: [String]

        var isCounty: Bool {
            isCountyPage(path)
        }

        func score(for query: Set<String>) -> Int? {
            var score = 0
            for token in query {
                if titleWords.contains(token) {
                    score += 4
                } else if words.contains(token) {
                    score += 2
                } else if token.count >= 2, token.allSatisfy(\.isLetter),
                          words.contains(where: { $0.hasPrefix(token) }) {
                    score += 1
                } else {
                    return nil
                }
            }
            return score
        }
    }

    private static func searchEntries(from snapshot: Snapshot, edition: Edition) throws -> [SearchEntry] {
        let archive = try ZIMArchive(fileURL: snapshot.file)
        guard archive.entryCount <= maximumEntries else { return [] }
        return try (0..<archive.entryCount).compactMap { index in
            try Task.checkCancellation()
            guard let resource = try archive.article(at: index), HouseholdShareBook.isPagePath(resource.path),
                  resource.path != edition.creditsPath, let main = try mainContent(of: resource) else { return nil }
            let text = try main.text()
            let answerSections = try answerSections(in: main, path: resource.path, edition: edition)
            return SearchEntry(path: resource.path, title: resource.title, excerpt: String(text.prefix(240)),
                               titleWords: HouseholdHostAnswer.words(resource.title), words: HouseholdHostAnswer.words(text),
                               answerSections: answerSections)
        }
    }

    private static func mainContent(of resource: ZIMArchive.Resource) throws -> Element? {
        guard resource.mimeType == "text/html", resource.data.count <= maximumPageBytes,
              let html = String(data: resource.data, encoding: .utf8) else { return nil }
        return try SwiftSoup.parse(html).select("main").first()
    }

    private static func search(query: String, entries: [SearchEntry], edition: Edition) -> Data {
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let terms = HouseholdHostAnswer.words(query)
        guard !terms.isEmpty else {
            return page(title: edition.searchTitle, content: "<p>\(escape(edition.searchPrompt))</p>", edition: edition)
        }
        let results = matches(for: terms, entries: entries).compactMap { match -> String? in
            guard let href = HouseholdShareBook.pageURL(match.path, bookID: edition.id) else { return nil }
            return "<li><a href=\"\(escape(href))\">\(escape(match.title))</a>"
                + "<p>\(escape(match.excerpt))</p></li>"
        }
        let content = results.isEmpty ? "<p>No matching pages in this edition.</p>" : "<ol>\(results.joined())</ol>"
        return page(title: edition.searchTitle, content: content, edition: edition, query: query)
    }

    private static func matches(for terms: Set<String>, entries: [SearchEntry]) -> [HouseholdShareBook.Match] {
        guard !terms.isEmpty else { return [] }
        let ranked = entries.compactMap { entry -> (entry: SearchEntry, score: Int)? in
            guard let score = entry.score(for: terms) else { return nil }
            return (entry, score)
        }
        let matches = ranked.sorted { first, second in
            if first.score == second.score { return first.entry.path < second.entry.path }
            return first.score > second.score
        }
        return matches.prefix(20).map { match in
            HouseholdShareBook.Match(path: match.entry.path, title: match.entry.title, excerpt: match.entry.excerpt)
        }
    }

    private static func answerSections(in main: Element, path: String, edition: Edition) throws -> [String] {
        if path.hasPrefix("radio-") {
            guard isCountyPage(path) else { return [] }
            return try main.select("li").array().map { try $0.text() }
        }
        guard path != "index.html" else { return [] }
        return try main.children().array()
            .prefix(while: { (try? $0.text()) != "Original agency sources" })
            .filter { ($0.tagName() == "p" || (edition == .starter && $0.tagName() == "pre")) && $0.children().isEmpty() }
            .map { try $0.text() }
    }

    private static func isCountyPage(_ path: String) -> Bool {
        let parts = path.dropLast(5).split(separator: "-")
        return parts.count == 3 && parts[0] == "radio" && parts[2].count == 5 && parts[2].allSatisfy(\.isNumber)
    }

    private static func answerPassages(for terms: Set<String>, entries: [SearchEntry],
                                       edition: Edition) -> [HouseholdHostAnswer.Passage] {
        let locationTerms = terms.subtracting(genericRadioTerms)
        let candidates = entries.compactMap { entry -> HouseholdHostAnswer.Passage? in
            guard !entry.answerSections.isEmpty else { return nil }
            let matching = terms.intersection(entry.words)
            let titleMatch = terms.intersection(entry.titleWords)
            let identifiers = matching.filter { term in
                (term.count == 6 && term.allSatisfy(\.isNumber))
                    || (term.count >= 4 && term.contains(where: \.isNumber) && term.contains(where: \.isLetter))
            }
            guard matching.count >= min(terms.count, 2) || (entry.isCounty && !identifiers.isEmpty)
            else { return nil }
            if entry.isCounty, identifiers.isEmpty, locationTerms.isDisjoint(with: entry.titleWords) { return nil }
            let ranked = entry.answerSections.map { text in
                (text, terms.intersection(HouseholdHostAnswer.words(text)).count)
            }.sorted { $0.1 > $1.1 }
            let text = ranked.prefix(4).map(\.0).joined(separator: " ")
            return HouseholdHostAnswer.Passage(title: entry.title, excerpt: String(text.prefix(500)),
                                               location: .bookPage(entry.path, bookID: edition.id),
                                               score: matching.count * 2 + titleMatch.count * 2 + identifiers.count * 8)
        }
        return Array(candidates.sorted { $0.score > $1.score }.prefix(6))
    }

    private static let genericRadioTerms: Set<String> = [
        "area", "band", "code", "codes", "coverage", "county", "frequencies", "frequency", "mhz",
        "near", "noaa", "radio", "same", "station", "stations", "transmitter", "tune", "use", "weather"
    ]

    private static func render(_ node: Node, depth: Int, edition: Edition) -> String {
        guard depth <= 16 else { return "" }
        if let text = node as? TextNode { return escape(text.getWholeText()) }
        guard let element = node as? Element else { return "" }
        let tag = element.tagName()
        guard allowedTags.contains(tag) || tag == "a" else { return "" }
        let content = element.getChildNodes().map { render($0, depth: depth + 1, edition: edition) }.joined()
        if tag == "a" {
            guard let target = try? element.attr("href"),
                  let href = HouseholdShareBook.pageURL(target, bookID: edition.id) ?? sourceLink(target, edition: edition)
            else { return content }
            return "<a href=\"\(escape(href))\">\(content)</a>"
        }
        return "<\(tag)>\(content)</\(tag)>"
    }

    private static func page(title: String, content: String, edition: Edition, query: String = "") -> Data {
        let contents = HouseholdShareBook.pageURL("index.html", bookID: edition.id) ?? "/household"
        let credits = HouseholdShareBook.pageURL(edition.creditsPath, bookID: edition.id) ?? "/household"
        let bookField = edition == .weather ? "" : "<input name=\"book-id\" type=\"hidden\" value=\"\(escape(edition.id))\">"
        let html = """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        :root{color-scheme:light dark}body{margin:2rem auto;padding:0 1.25rem;max-width:42rem;font:1rem/1.55 system-ui,sans-serif}
        nav{display:flex;gap:1rem;flex-wrap:wrap}pre{white-space:pre-wrap}input,button{font:inherit}li>p{margin-top:0}
        </style>
        </head><body>
        <nav><a href="/household">Household</a><a href="\(escape(contents))">Book contents</a>
        <a href="\(escape(credits))">Source and license notes</a></nav>
        <form action="/household" method="get" role="search">
        \(bookField)
        <label for="\(edition.id)-query">Search this book</label>
        <input id="\(edition.id)-query" name="book-search" type="search" maxlength="120" value="\(escape(query))">
        <button type="submit">Search</button></form>
        <main>\(content)</main>
        </body></html>
        """
        return Data(html.utf8)
    }

    private static func sourceLink(_ target: String, edition: Edition) -> String? {
        guard let url = URLComponents(string: target), url.scheme == "https",
              let host = url.host,
              host == "www.weather.gov" || host == "www.cdc.gov" || edition.additionalSourceHosts.contains(host),
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        return url.string
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// The archive is opened and indexed only after writing the exact bytes verified above.
    private final class Snapshot: Sendable {
        let file: URL
        private let directory: URL

        init(data: Data) throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            file = directory.appendingPathComponent("book.zim")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                try data.write(to: file, options: .withoutOverwriting)
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }
}
