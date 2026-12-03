import CryptoKit
import Foundation
import SwiftSoup
import ZIMArchive

/// Offers the reviewed public weather edition to guests as a read-only book.
enum HouseholdWeatherGuestBook {
    private static let maximumArchiveBytes = 1_048_576
    private static let maximumPageBytes = 65_536
    private static let maximumEntries: UInt32 = 4_000
    private static let allowedTags: Set<String> = ["h1", "h2", "p", "ul", "li", "strong", "pre"]
    private static let sourceHosts: Set<String> = ["www.weather.gov", "www.cdc.gov"]

    @MainActor
    static func prepare() async -> HouseholdShareBook? {
        guard let entry = PackCatalog.entries.first(where: {
            $0.pack.id == "nws-weather-safety" && $0.isDefault && $0.allowsArchiveSharing
        }) else { return nil }
        let catalog = NearbyArchiveCatalog(downloads: .shared)
        guard let pin = catalog.pins.first(where: { $0.id == entry.pack.editionKey }),
              let file = await catalog.source(pin), !Task.isCancelled else { return nil }
        let title = entry.pack.title
        let task = Task.detached(priority: .userInitiated) {
            prepare(file: file, pin: pin, title: title)
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    static func prepare(file: URL, pin: NearbyPublicManifest, title: String) -> HouseholdShareBook? {
        guard !Task.isCancelled, pin.byteCount <= maximumArchiveBytes,
              let input = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? input.close() }
        guard let data = try? input.read(upToCount: pin.byteCount + 1), data.count == pin.byteCount,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == pin.sha256,
              let snapshot = try? Snapshot(data: data) else { return nil }
        guard let entries = try? searchEntries(from: snapshot), !entries.isEmpty, !Task.isCancelled else { return nil }
        return HouseholdShareBook(title: title, render: { path in
            render(path: path, from: snapshot)
        }, search: { query in
            search(query: query, entries: entries)
        })
    }

    private static func render(path: String, from snapshot: Snapshot) -> Data? {
        guard isBookPath(path), let archive = try? ZIMArchive(fileURL: snapshot.file),
              let resource = try? archive.resource(at: path), resource.path == path,
              let main = try? mainContent(of: resource) else { return nil }
        let content = main.getChildNodes().map { render($0, depth: 0) }.joined()
        return page(title: resource.title, content: content)
    }

    private struct SearchEntry: Sendable {
        let path: String
        let title: String
        let excerpt: String
        let titleWords: Set<String>
        let words: Set<String>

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

    private static func searchEntries(from snapshot: Snapshot) throws -> [SearchEntry] {
        let archive = try ZIMArchive(fileURL: snapshot.file)
        guard archive.entryCount <= maximumEntries else { return [] }
        return try (0..<archive.entryCount).compactMap { index in
            try Task.checkCancellation()
            guard let resource = try archive.article(at: index), isBookPath(resource.path),
                  resource.path != "credits.html", let main = try mainContent(of: resource) else { return nil }
            let text = try main.text()
            return SearchEntry(path: resource.path, title: resource.title, excerpt: String(text.prefix(240)),
                               titleWords: words(in: resource.title), words: words(in: text))
        }
    }

    private static func mainContent(of resource: ZIMArchive.Resource) throws -> Element? {
        guard resource.mimeType == "text/html", resource.data.count <= maximumPageBytes,
              let html = String(data: resource.data, encoding: .utf8) else { return nil }
        return try SwiftSoup.parse(html).select("main").first()
    }

    private static func search(query: String, entries: [SearchEntry]) -> Data {
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let terms = words(in: query)
        guard !terms.isEmpty else {
            return page(title: "Search weather references", content: "<p>Enter a county, alert code, or topic.</p>")
        }
        let ranked = entries.compactMap { entry -> (entry: SearchEntry, score: Int)? in
            guard let score = entry.score(for: terms) else { return nil }
            return (entry, score)
        }
        let matches = ranked.sorted { first, second in
            if first.score == second.score { return first.entry.path < second.entry.path }
            return first.score > second.score
        }
        let results = matches.prefix(20).compactMap { match -> String? in
            let match = match.entry
            guard let href = bookLink(match.path) else { return nil }
            return "<li><a href=\"\(escape(href))\">\(escape(match.title))</a>"
                + "<p>\(escape(match.excerpt))</p></li>"
        }
        let content = results.isEmpty ? "<p>No matching pages in this edition.</p>" : "<ol>\(results.joined())</ol>"
        return page(title: "Search weather references", content: content, query: query)
    }

    private static func words(in text: String) -> Set<String> {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func render(_ node: Node, depth: Int) -> String {
        guard depth <= 16 else { return "" }
        if let text = node as? TextNode { return escape(text.getWholeText()) }
        guard let element = node as? Element else { return "" }
        let tag = element.tagName()
        guard allowedTags.contains(tag) || tag == "a" else { return "" }
        let content = element.getChildNodes().map { render($0, depth: depth + 1) }.joined()
        if tag == "a" {
            guard let target = try? element.attr("href"),
                  let href = bookLink(target) ?? sourceLink(target) else { return content }
            return "<a href=\"\(escape(href))\">\(content)</a>"
        }
        return "<\(tag)>\(content)</\(tag)>"
    }

    private static func page(title: String, content: String, query: String = "") -> Data {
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
        <nav><a href="/household">Household</a><a href="/household?book=index.html">Book contents</a>
        <a href="/household?book=credits.html">Source and license notes</a></nav>
        <form action="/household" method="get" role="search">
        <label for="weather-query">Search this book</label>
        <input id="weather-query" name="book-search" type="search" maxlength="120" value="\(escape(query))">
        <button type="submit">Search</button></form>
        <main>\(content)</main>
        </body></html>
        """
        return Data(html.utf8)
    }

    private static func bookLink(_ path: String) -> String? {
        isBookPath(path) ? "/household?book=" + path : nil
    }

    private static func isBookPath(_ path: String) -> Bool {
        guard (6...96).contains(path.utf8.count), path.hasSuffix(".html") else { return false }
        return path.dropLast(5).utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }

    private static func sourceLink(_ target: String) -> String? {
        guard let url = URLComponents(string: target), url.scheme == "https",
              let host = url.host, sourceHosts.contains(host),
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
