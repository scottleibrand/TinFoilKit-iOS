import Foundation

struct AskHistorySource: Codable, Equatable, Identifiable, Sendable {
    enum Location: Codable, Equatable, Sendable {
        case archive(id: UUID, path: String)
        case web(URL)
    }

    let id: UUID
    let title: String
    let origin: String
    let excerpt: String
    let location: Location

    init(id: UUID = UUID(), title: String, origin: String, excerpt: String, location: Location) {
        self.id = id
        self.title = title
        self.origin = origin
        self.excerpt = excerpt
        self.location = location
    }

    fileprivate var isValid: Bool {
        guard (1...4_096).contains(title.utf8.count), (1...4_096).contains(origin.utf8.count),
              excerpt.utf8.count <= 24 * 1_024 else { return false }
        switch location {
        case let .archive(_, path):
            // Archive URLs include a synthetic PDF page reference. Keep every byte of the path.
            return (1...16_384).contains(path.utf8.count) && !path.utf8.contains(0)
        case let .web(url):
            guard url.absoluteString.utf8.count <= 4_096,
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  components.host?.isEmpty == false, components.user == nil, components.password == nil else {
                return false
            }
            return true
        }
    }
}

struct AskHistoryTurn: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let question: String
    let answer: String?
    let quoteIndices: [Int]
    let includedHouseholdNotes: Bool?
    let modelTitle: String?
    let sources: [AskHistorySource]

    init(id: UUID = UUID(), date: Date = Date(), question: String, answer: String?,
         quoteIndices: [Int], sources: [AskHistorySource], includedHouseholdNotes: Bool? = nil, modelTitle: String? = nil) {
        self.id = id
        self.date = date
        self.question = question
        self.answer = answer
        self.quoteIndices = quoteIndices
        self.includedHouseholdNotes = includedHouseholdNotes
        self.modelTitle = modelTitle
        self.sources = sources
    }

    fileprivate var isValid: Bool {
        guard date.timeIntervalSinceReferenceDate.isFinite, question.utf8.count <= 8_192,
              !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (modelTitle?.utf8.count ?? 0) <= 80,
              (1...64).contains(sources.count), sources.allSatisfy(\.isValid),
              Set(sources.map(\.id)).count == sources.count,
              quoteIndices.count <= sources.count, Set(quoteIndices).count == quoteIndices.count,
              quoteIndices.allSatisfy({ index in
                  sources.indices.contains(index) &&
                      !sources[index].excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }) else { return false }
        if let answer {
            return answer.utf8.count <= 96 * 1_024 && !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !quoteIndices.isEmpty
    }
}

struct AskHistoryThread: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let updatedAt: Date
    let turns: [AskHistoryTurn]

    var title: String {
        guard let question = turns.first?.question else { return "Ask conversation" }
        let words = question.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count <= 80 ? words : String(words.prefix(79)) + "…"
    }
}

actor AskHistoryStore {
    static let shared = AskHistoryStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("AskHistory", isDirectory: true)
    )

    enum Error: LocalizedError {
        case invalidTurn, invalidStorage, full

        var errorDescription: String? {
            switch self {
            case .invalidTurn: "This Ask result couldn’t be saved to history."
            case .invalidStorage: "Ask history storage couldn’t be read."
            case .full: "Ask history is full. Delete a conversation, or start a new one if only this conversation is full."
            }
        }
    }

    private struct File: Codable {
        let schemaVersion: Int
        let thread: AskHistoryThread
    }

    private struct StoredFile {
        let id: UUID
        let url: URL
        let byteCount: Int
    }

    private static let maximumThreads = 100
    private static let maximumTurns = 50
    private static let maximumThreadBytes = 4 * 1_024 * 1_024
    private static let maximumHistoryBytes = 32 * 1_024 * 1_024
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    func threads() throws -> [AskHistoryThread] {
        var ids: Set<UUID> = []
        // A malformed thread should never hide other conversations.
        return try storedFiles().compactMap { file in
            guard let thread = try? read(file), ids.insert(thread.id).inserted else { return nil }
            return thread
        }.sorted { lhs, rhs in
            lhs.updatedAt == rhs.updatedAt ? lhs.id.uuidString < rhs.id.uuidString : lhs.updatedAt > rhs.updatedAt
        }
    }

    @discardableResult
    func append(_ turn: AskHistoryTurn, to id: UUID, replacingLastQuote: Bool = false) throws -> AskHistoryThread {
        guard turn.isValid else { throw Error.invalidTurn }
        let files = try storedFiles()
        let existing = files.first { $0.id == id }
        let thread: AskHistoryThread?
        if let existing {
            thread = try read(existing)
        } else {
            guard files.count < Self.maximumThreads else { throw Error.full }
            thread = nil
        }
        var turns = thread?.turns ?? []
        if replacingLastQuote, let last = turns.last, last.answer == nil, turn.answer != nil,
           last.question == turn.question {
            turns.removeLast()
        }
        if let duplicate = turns.first(where: { $0.id == turn.id }) {
            guard duplicate == turn, let thread else { throw Error.invalidTurn }
            return thread
        }
        guard turns.count < Self.maximumTurns else { throw Error.full }
        turns.append(turn)
        let revised = AskHistoryThread(id: id, updatedAt: max(turn.date, thread?.updatedAt ?? turn.date), turns: turns)
        let bytes = try JSONEncoder().encode(File(schemaVersion: 1, thread: revised))
        guard bytes.count <= Self.maximumThreadBytes else { throw Error.full }
        var remaining = Self.maximumHistoryBytes - bytes.count
        for file in files where file.url != existing?.url && file.byteCount <= Self.maximumThreadBytes {
            guard file.byteCount <= remaining else { throw Error.full }
            remaining -= file.byteCount
        }
        let destination = existing?.url ?? directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
        try write(bytes, to: destination)
        return revised
    }

    func delete(_ id: UUID) throws {
        for file in try storedFiles() where file.id == id {
            try FileManager.default.removeItem(at: file.url)
        }
    }

    func clear() throws {
        for file in try storedFiles() {
            try FileManager.default.removeItem(at: file.url)
        }
    }

    private func read(_ file: StoredFile) throws -> AskHistoryThread {
        guard (1...Self.maximumThreadBytes).contains(file.byteCount) else { throw Error.invalidStorage }
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: Self.maximumThreadBytes + 1), bytes.count == file.byteCount,
              let document = try? JSONDecoder().decode(File.self, from: bytes), document.schemaVersion == 1,
              document.thread.id == file.id, document.thread.updatedAt.timeIntervalSinceReferenceDate.isFinite,
              (1...Self.maximumTurns).contains(document.thread.turns.count),
              Set(document.thread.turns.map(\.id)).count == document.thread.turns.count,
              document.thread.turns.allSatisfy(\.isValid) else { throw Error.invalidStorage }
        return document.thread
    }

    private func storedFiles() throws -> [StoredFile] {
        let manager = FileManager.default
        guard directory.isFileURL else { throw Error.invalidStorage }
        do {
            let folder = try manager.attributesOfItem(atPath: directory.path)
            guard folder[.type] as? FileAttributeType == .typeDirectory else { throw Error.invalidStorage }
            let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
            return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                   options: .skipsHiddenFiles).compactMap { url in
                guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                      let properties = try? url.resourceValues(forKeys: keys), properties.isRegularFile == true,
                      properties.isSymbolicLink == false, let size = properties.fileSize, size >= 0 else { return nil }
                return StoredFile(id: id, url: url, byteCount: size)
            }.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            return []
        }
    }

    private func write(_ bytes: Data, to destination: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try bytes.write(to: destination, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: destination, options: .atomic)
        #endif
    }
}
