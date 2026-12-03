import Foundation
import PDFKit
import SQLite3
import SwiftSoup

public struct ArchivePDFReference: Sendable {
    public let path: String
    public let pageIndex: Int
    private static let prefix = "tinfoil-pdf-page:"

    var articlePath: String { "\(Self.prefix)\(pageIndex)/\(path)" }

    init(path: String, pageIndex: Int) {
        self.path = path
        self.pageIndex = pageIndex
    }

    public init?(articlePath: String) {
        guard articlePath.hasPrefix(Self.prefix) else { return nil }
        let rest = articlePath.dropFirst(Self.prefix.count)
        guard let separator = rest.firstIndex(of: "/"),
              let page = Int(rest[..<separator]), page >= 0 else { return nil }
        let path = String(rest[rest.index(after: separator)...])
        guard !path.isEmpty else { return nil }
        self.init(path: path, pageIndex: page)
    }
}

public enum ArchiveSearchMode: String, Sendable {
    case fullText
    case titlesOnly
}

public struct ArticleIndex: Sendable {
    public struct Match: Identifiable, Sendable {
        public var id: String { path }
        public let path: String
        public let title: String
        public let excerpt: String
        public let rank: Double

        public init(path: String, title: String, excerpt: String, rank: Double) {
            self.path = path
            self.title = title
            self.excerpt = excerpt
            self.rank = rank
        }
    }

    private let file: URL
    private var staging: URL {
        file.deletingLastPathComponent().appendingPathComponent(".articles-v3-in-progress.sqlite")
    }
    private var previousIndexes: [(file: URL, partial: Bool, hasLabels: Bool)] {
        let directory = file.deletingLastPathComponent()
        return [
            (directory.appendingPathComponent("articles-v2.sqlite"), false, true),
            (directory.appendingPathComponent("articles-v1.sqlite"), false, false),
            (directory.appendingPathComponent(".articles-v2-in-progress.sqlite"), true, true),
            (directory.appendingPathComponent(".articles-v1-in-progress.sqlite"), true, false)
        ]
    }
    private var indexFiles: [URL] { [file, staging] + previousIndexes.map(\.file) }
    private var storageFiles: [URL] {
        indexFiles.flatMap { index in
            [index] + ["-wal", "-shm", "-journal"].map { URL(fileURLWithPath: index.path + $0) }
        }
    }
    private var modeFile: URL {
        file.deletingLastPathComponent().appendingPathComponent("search-mode")
    }
    private var selectedMode: ArchiveSearchMode? {
        guard let text = try? String(contentsOf: modeFile, encoding: .utf8) else { return nil }
        return ArchiveSearchMode(rawValue: text)
    }
    private static let buildLock = NSLock()
    private static let publicationLock = NSLock()
    private static let batchSize: UInt32 = 256
    private static let batchDuration: Duration = .seconds(1)
    private static let minimumFreeBytes: UInt64 = 128 * 1024 * 1024
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(archiveURL: URL) {
        file = archiveURL.deletingLastPathComponent().appendingPathComponent("articles-v3.sqlite")
    }

    public var isReady: Bool {
        selectedMode != .titlesOnly && FileManager.default.fileExists(atPath: file.path)
    }

    public var hasSearchableIndex: Bool {
        selectedMode != .titlesOnly && indexFiles.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func searchMode(for archive: InstalledArchive) -> ArchiveSearchMode {
        if let selectedMode { return selectedMode }
        if hasSearchableIndex { return .fullText }
        return Self.defaultSearchMode(for: archive.pack)
    }

    public static func defaultSearchMode(for pack: PublishedPack?) -> ArchiveSearchMode {
        switch pack?.id {
        case "wikipedia-en-all-maxi", "wikipedia-en-all-nopic": .titlesOnly
        default: .fullText
        }
    }

    public var storedBytes: Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey]
        return storageFiles.reduce(Int64(0)) { total, file in
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else {
                return total
            }
            let bytes = Int64(values.fileAllocatedSize ?? values.fileSize ?? 0)
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            return overflow ? .max : sum
        }
    }

    /// Persist the choice before discarding a rebuildable full-text index.
    /// Call off the main actor after the indexing queue has stopped its active build.
    public func setSearchMode(_ mode: ArchiveSearchMode) throws {
        try Self.buildLock.withLock {
            try Self.publicationLock.withLock {
                try Task.checkCancellation()
                try writeMode(mode)
                guard mode == .titlesOnly else { return }
                var failure: Error?
                for file in storageFiles {
                    do {
                        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        guard values.isRegularFile == true || values.isSymbolicLink == true else {
                            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: file])
                        }
                        try FileManager.default.removeItem(at: file)
                    } catch {
                        let failureCode = error as NSError
                        if failureCode.domain == NSCocoaErrorDomain,
                           [CocoaError.fileNoSuchFile.rawValue, CocoaError.fileReadNoSuchFile.rawValue].contains(failureCode.code) {
                            continue
                        }
                        if failure == nil { failure = error }
                    }
                }
                if let failure { throw failure }
            }
        }
    }

    /// The new archive folder is still private to the installer and contains no index.
    func writeMode(_ mode: ArchiveSearchMode) throws {
        try Data(mode.rawValue.utf8).write(to: modeFile, options: .atomic)
    }

    /// Use a background task. Committed batches survive interruption and can be searched while building.
    public func build(
        archiveURL: URL,
        progress: (Double) -> Void = { _ in }
    ) throws {
        try Self.buildLock.withLock {
            try buildLocked(archiveURL: archiveURL, progress: progress)
        }
    }

    private func buildLocked(archiveURL: URL, progress: (Double) -> Void) throws {
        guard selectedMode != .titlesOnly, !isReady else { return }
        try Task.checkCancellation()
        if try promoteUnchangedIndex() {
            progress(1)
            return
        }
        let archive = try ZIMArchive(fileURL: archiveURL)
        let directory = file.deletingLastPathComponent()
        let total = archive.entryCount
        try checkFreeSpace(in: directory)
        do {
            try withDatabase(at: staging, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) { db in
                try execute("BEGIN", on: db)
                try execute(
                    """
                    CREATE VIRTUAL TABLE IF NOT EXISTS articles USING fts5(
                        path UNINDEXED, title, body, label UNINDEXED, tokenize='unicode61 remove_diacritics 2'
                    )
                    """,
                    on: db
                )
                try execute("CREATE TABLE IF NOT EXISTS index_progress (next_entry INTEGER NOT NULL)", on: db)
                try execute("INSERT INTO index_progress SELECT 0 WHERE NOT EXISTS (SELECT 1 FROM index_progress)", on: db)
                try execute("COMMIT", on: db)
                var cursor = try withStatement("SELECT next_entry FROM index_progress", on: db) { statement in
                    guard sqlite3_step(statement) == SQLITE_ROW else { throw error(for: db) }
                    let saved = sqlite3_column_int64(statement, 0)
                    guard (0...Int64(total)).contains(saved) else {
                        throw IndexError(message: "The saved search progress is invalid.", code: SQLITE_CORRUPT)
                    }
                    return UInt32(saved)
                }
                try withStatement("INSERT INTO articles(path, title, body, label) VALUES (?, ?, ?, ?)", on: db) { insert in
                    while cursor < total {
                        progress(Double(cursor) / Double(total))
                        try Task.checkCancellation()
                        try checkFreeSpace(in: directory)
                        let limit = cursor + min(Self.batchSize, total - cursor)
                        let deadline = ContinuousClock.now + Self.batchDuration
                        var end = cursor
                        try execute("BEGIN", on: db)
                        while end < limit {
                            if end > cursor, Task.isCancelled || ContinuousClock.now >= deadline { break }
                            try Task.checkCancellation()
                            try autoreleasepool {
                                try Self.indexEntry(at: end, in: archive) { path, title, body, label in
                                    try bind(path, at: 1, to: insert, on: db)
                                    try bind(title, at: 2, to: insert, on: db)
                                    try bind(body, at: 3, to: insert, on: db)
                                    try bind(label, at: 4, to: insert, on: db)
                                    guard sqlite3_step(insert) == SQLITE_DONE else { throw error(for: db) }
                                    sqlite3_reset(insert)
                                    sqlite3_clear_bindings(insert)
                                }
                            }
                            end += 1
                        }
                        try execute("UPDATE index_progress SET next_entry = \(end)", on: db)
                        try execute("COMMIT", on: db)
                        cursor = end
                    }
                }
            }
        } catch let failure as IndexError {
            if failure.code == SQLITE_CORRUPT || failure.code == SQLITE_NOTADB {
                Self.publicationLock.withLock { try? FileManager.default.removeItem(at: staging) }
            }
            throw failure
        }
        try Self.publicationLock.withLock {
            try FileManager.default.moveItem(at: staging, to: file)
            for previous in previousIndexes { try? FileManager.default.removeItem(at: previous.file) }
        }
        progress(1)
    }

    // A v2 index with no title-only PDF rows already contains everything v3 would add.
    private func promoteUnchangedIndex() throws -> Bool {
        let previous = previousIndexes[0].file
        guard FileManager.default.fileExists(atPath: previous.path),
              !FileManager.default.fileExists(atPath: staging.path) else { return false }
        let needsRebuild = try? withDatabase(at: previous, flags: SQLITE_OPEN_READONLY) { db in
            try withStatement("""
                SELECT 1 FROM articles
                WHERE path GLOB 'tinfoil-pdf-page:*' AND body = '' AND title = label
                LIMIT 1
                """, on: db) { statement in
                switch sqlite3_step(statement) {
                case SQLITE_ROW: return true
                case SQLITE_DONE: return false
                default: throw error(for: db)
                }
            }
        }
        try Task.checkCancellation()
        guard needsRebuild == false else { return false }
        try Self.publicationLock.withLock {
            try FileManager.default.moveItem(at: previous, to: file)
            for previous in previousIndexes { try? FileManager.default.removeItem(at: previous.file) }
        }
        return true
    }

    private static func indexEntry(
        at index: UInt32, in archive: ZIMArchive, add: (String, String, String, String) throws -> Void
    ) throws {
        if let article = try archive.article(at: index, maximumBytes: 512 * 1024) {
            let html = String(decoding: article.data, as: UTF8.self)
            try add(article.path, article.title, SwiftSoup.parse(html).body()?.text() ?? "", "")
            return
        }
        guard let entry = try archive.pdfEntry(at: index) else { return }
        let candidate: PDFDocument?
        do {
            candidate = try archive.pdfDocument(at: entry.path)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw error
        } catch {
            candidate = nil
        }
        guard let document = candidate, document.pageCount > 0 else {
            let reference = ArchivePDFReference(path: entry.path, pageIndex: 0)
            try add(reference.articlePath, entry.title, "", entry.title)
            return
        }
        for pageIndex in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                let body = String(document.page(at: pageIndex)?.string?.prefix(512 * 1024) ?? "")
                guard pageIndex == 0 || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                let reference = ArchivePDFReference(path: entry.path, pageIndex: pageIndex)
                // Index the title once so a title-only search opens the first page.
                try add(reference.articlePath, pageIndex == 0 ? entry.title : "", body,
                        "\(entry.title) · p. \(pageIndex + 1)")
            }
        }
    }

    private func checkFreeSpace(in directory: URL) throws {
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: directory.path)
        if let available = attributes[.systemFreeSize] as? NSNumber,
           available.uint64Value < Self.minimumFreeBytes {
            throw IndexError(message: "Free up device storage and retry to continue indexing.", code: SQLITE_FULL)
        }
    }

    public func search(
        _ query: String, passageWords: Int = 22, includeIncomplete: Bool = false, prefixMatching: Bool = false
    ) throws -> [Match] {
        let tokens = prefixMatching
            ? query.split { !$0.isLetter && !$0.isNumber }.prefix(12)
            : query.split(whereSeparator: \.isWhitespace).prefix(12)
        guard !tokens.isEmpty else { return [] }
        let expression = tokens.map { token in
            let quoted = "\"" + token.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            return prefixMatching && token.count >= 3 ? quoted + "*" : quoted
        }.joined(separator: " AND ")
        return try Self.publicationLock.withLock {
            try Task.checkCancellation()
            guard selectedMode != .titlesOnly else { return [] }
            if FileManager.default.fileExists(atPath: file.path) {
                return try searchIndex(at: file, expression: expression, passageWords: passageWords, hasLabels: true)
            }
            let staged = Result {
                try includeIncomplete
                    ? searchStagedIndex(at: staging, expression: expression, passageWords: passageWords, hasLabels: true)
                    : []
            }
            let older = Result {
                guard let previous = previousIndexes.first(where: {
                    (includeIncomplete || !$0.partial) && FileManager.default.fileExists(atPath: $0.file.path)
                }) else { return [Match]() }
                if previous.partial {
                    return try searchStagedIndex(at: previous.file, expression: expression,
                                                 passageWords: passageWords, hasLabels: previous.hasLabels)
                }
                return try searchIndex(at: previous.file, expression: expression,
                                       passageWords: passageWords, hasLabels: previous.hasLabels)
            }
            try Task.checkCancellation()
            let groups = [staged, older].compactMap { try? $0.get() }
            if groups.allSatisfy(\.isEmpty) {
                _ = try staged.get()
                _ = try older.get()
            }
            var paths: Set<String> = []
            // Preserve ranked results from both indexes without comparing their independent scores.
            let combined = (0..<(groups.map(\.count).max() ?? 0)).flatMap { position in
                groups.compactMap { $0.indices.contains(position) ? $0[position] : nil }
            }
            return Array(combined.filter { paths.insert($0.path).inserted }.prefix(30))
        }
    }

    private func searchStagedIndex(
        at url: URL, expression: String, passageWords: Int, hasLabels: Bool
    ) throws -> [Match] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try searchIndex(at: url, expression: expression, passageWords: passageWords, hasLabels: hasLabels)
        } catch let failure as IndexError where failure.code == SQLITE_BUSY || failure.code == SQLITE_LOCKED
            || failure.code == SQLITE_ERROR {
            // The schema may still be in its first uncommitted transaction.
            return []
        }
    }

    private func searchIndex(
        at url: URL, expression: String, passageWords: Int, hasLabels: Bool
    ) throws -> [Match] {
        let title = hasLabels ? "coalesce(nullif(label, ''), title)" : "title"
        return try withDatabase(at: url, flags: SQLITE_OPEN_READONLY) { db in
            sqlite3_progress_handler(db, 1_000, { _ in Task<Never, Never>.isCancelled ? 1 : 0 }, nil)
            defer { sqlite3_progress_handler(db, 0, nil, nil) }
            return try withStatement("""
                SELECT path, \(title), snippet(articles, 2, '', '', '…', ?), bm25(articles, 0.0, 4.0, 1.0)
                FROM articles WHERE articles MATCH ? ORDER BY 4 LIMIT 30
                """, on: db) { statement in
                guard sqlite3_bind_int(statement, 1, Int32(max(1, min(64, passageWords)))) == SQLITE_OK else {
                    throw error(for: db)
                }
                try bind(expression, at: 2, to: statement, on: db)
                var matches: [Match] = []
                var status = sqlite3_step(statement)
                while status == SQLITE_ROW {
                    try Task.checkCancellation()
                    matches.append(Match(
                        path: String(cString: sqlite3_column_text(statement, 0)),
                        title: String(cString: sqlite3_column_text(statement, 1)),
                        excerpt: String(cString: sqlite3_column_text(statement, 2)),
                        rank: sqlite3_column_double(statement, 3)
                    ))
                    status = sqlite3_step(statement)
                }
                try Task.checkCancellation()
                guard status == SQLITE_DONE else { throw error(for: db) }
                return matches
            }
        }
    }

    private func withDatabase<T>(
        at url: URL, flags: Int32, _ operation: (OpaquePointer) throws -> T
    ) throws -> T {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &connection, flags, nil)
        defer { sqlite3_close(connection) }
        guard status == SQLITE_OK, let connection else { throw error(for: connection) }
        sqlite3_busy_timeout(connection, flags == SQLITE_OPEN_READONLY ? 300 : 5_000)
        return try operation(connection)
    }

    private func withStatement<T>(
        _ sql: String, on db: OpaquePointer, _ operation: (OpaquePointer) throws -> T
    ) throws -> T {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard status == SQLITE_OK, let statement else { throw error(for: db) }
        return try operation(statement)
    }

    private func execute(_ sql: String, on db: OpaquePointer) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error(for: db) }
    }

    private func bind(_ value: String, at index: Int32, to statement: OpaquePointer, on db: OpaquePointer) throws {
        guard sqlite3_bind_text(statement, index, value, -1, Self.transient) == SQLITE_OK else {
            throw error(for: db)
        }
    }

    private func error(for db: OpaquePointer?) -> IndexError {
        let code = db.map { sqlite3_errcode($0) }
        if code == SQLITE_FULL {
            return IndexError(message: "Free up device storage and retry to continue indexing.", code: code)
        }
        let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open the search index."
        return IndexError(message: message, code: code)
    }

    private struct IndexError: LocalizedError {
        let message: String
        let code: Int32?
        var errorDescription: String? { message }
    }
}
