import CryptoKit
import Foundation

/// A deliberately narrow, plain-text snapshot of a selected Ask result or saved page.
struct NearbySharedText: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case ask, web, onlineAnswer }

    enum Provider: String, Codable, Sendable {
        case gpt, claude

        var title: String {
            switch self {
            case .gpt: "GPT"
            case .claude: "Claude"
            }
        }
    }

    struct Citation: Codable, Equatable, Identifiable, Sendable {
        let number: Int
        let title: String
        let origin: String
        let excerpt: String?
        let url: URL?

        var id: Int { number }

        init(number: Int, title: String, origin: String, excerpt: String? = nil, url: URL? = nil) {
            self.number = number
            self.title = title
            self.origin = origin
            self.excerpt = excerpt
            self.url = NearbySharedText.safePublisherURL(url)
        }

        private enum CodingKeys: String, CodingKey, CaseIterable { case number, title, origin, excerpt, url }

        init(from decoder: Decoder) throws {
            try NearbyTextKey.validate(decoder, keys: CodingKeys.allCases)
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            let url = try fields.decodeIfPresent(URL.self, forKey: .url)
            let citation = Self(number: try fields.decode(Int.self, forKey: .number),
                                title: try fields.decode(String.self, forKey: .title),
                                origin: try fields.decode(String.self, forKey: .origin),
                                excerpt: try fields.decodeIfPresent(String.self, forKey: .excerpt), url: url)
            guard citation.isValid, citation.url == url else { throw PayloadError.invalid }
            self = citation
        }

        fileprivate var isValid: Bool {
            (1...64).contains(number) && NearbySharedText.validText(title, upTo: 4_096) &&
                NearbySharedText.validText(origin, upTo: 4_096) &&
                NearbySharedText.validOptionalText(excerpt, upTo: 24 * 1_024)
        }
    }

    enum PayloadError: LocalizedError {
        case invalid, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalid: "This shared text has an unsupported format or invalid content."
            case .tooLarge: "The selected text is too large to share."
            }
        }
    }

    static let maximumBytes = 512 * 1_024
    private static let currentSchemaVersion = 1
    private let schemaVersion: Int
    let kind: Kind
    let title: String
    let date: Date
    let question: String?
    let answer: String?
    let citations: [Citation]
    let webText: String?
    let webURL: URL?
    let provider: Provider?

    init?(kind: Kind, title: String, date: Date = Date(), question: String? = nil, answer: String? = nil,
          citations: [Citation] = [], webText: String? = nil, webURL: URL? = nil, provider: Provider? = nil) {
        guard date.timeIntervalSinceReferenceDate.isFinite, Self.validText(title, upTo: 160),
              title == title.trimmingCharacters(in: .whitespacesAndNewlines),
              title.unicodeScalars.allSatisfy(Self.isTitleScalar) else { return nil }
        let cleanWebURL = Self.safePublisherURL(webURL)
        switch kind {
        case .ask:
            guard provider == nil, webText == nil, webURL == nil, question != nil || answer != nil || !citations.isEmpty,
                  Self.validOptionalText(question, upTo: 8_192), Self.validOptionalText(answer, upTo: 96 * 1_024),
                  citations.count <= 64, citations.allSatisfy(\.isValid),
                  Set(citations.map(\.number)).count == citations.count else { return nil }
        case .web:
            guard provider == nil, question == nil, answer == nil, citations.isEmpty, cleanWebURL != nil,
                  let webText, Self.validText(webText, upTo: 256 * 1_024) else { return nil }
        case .onlineAnswer:
            guard provider != nil, webText == nil, webURL == nil, Self.validOptionalText(question, upTo: 8_192),
                  let answer, Self.validText(answer, upTo: 96 * 1_024),
                  let numbers = Self.onlineReferenceNumbers(in: answer),
                  citations.count == numbers.count,
                  citations.allSatisfy({ citation in
                      guard let url = citation.url else { return false }
                      return citation.isValid && Self.canonicalOnlinePublisherURL(url) == url
                  }), Set(citations.compactMap(\.url)).count == citations.count,
                  Set(citations.map(\.number)) == numbers else { return nil }
        }
        self.schemaVersion = Self.currentSchemaVersion
        self.kind = kind
        self.title = title
        self.date = date
        self.question = question
        self.answer = answer
        self.citations = citations
        self.webText = webText
        self.webURL = cleanWebURL
        self.provider = provider
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, kind, title, date, question, answer, citations, webText, webURL, provider
    }

    init(from decoder: Decoder) throws {
        try NearbyTextKey.validate(decoder, keys: CodingKeys.allCases)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard try fields.decode(Int.self, forKey: .schemaVersion) == Self.currentSchemaVersion else { throw PayloadError.invalid }
        let webURL = try fields.decodeIfPresent(URL.self, forKey: .webURL)
        guard let value = Self(kind: try fields.decode(Kind.self, forKey: .kind),
                               title: try fields.decode(String.self, forKey: .title),
                               date: try fields.decode(Date.self, forKey: .date),
                               question: try fields.decodeIfPresent(String.self, forKey: .question),
                               answer: try fields.decodeIfPresent(String.self, forKey: .answer),
                               citations: try fields.decode([Citation].self, forKey: .citations),
                               webText: try fields.decodeIfPresent(String.self, forKey: .webText), webURL: webURL,
                               provider: try fields.decodeIfPresent(Provider.self, forKey: .provider)),
              value.webURL == webURL else { throw PayloadError.invalid }
        self = value
    }

    static func decode(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw PayloadError.tooLarge }
        guard let text = try? JSONDecoder().decode(Self.self, from: bytes) else { throw PayloadError.invalid }
        return text
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(self)
        guard bytes.count <= Self.maximumBytes else { throw PayloadError.tooLarge }
        return bytes
    }

    static func onlineReferenceNumbers(in answer: String) -> Set<Int>? {
        guard answer.utf8.count <= 96 * 1_024, !answer.contains("]("), !containsURLSyntax(answer) else { return nil }
        let numbers = AnswerCitations.indices(in: answer, sourceCount: 64)
        guard !numbers.isEmpty, !answer.replacing(#/\[[0-9]+\]/#, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Set(numbers.map { $0 + 1 })
    }

    static func containsURLSyntax(_ text: String) -> Bool {
        text.contains("://") || text.firstMatch(of: #/(?i)\b(?:mailto|data|tel):[^\s]/#) != nil
    }

    private static let onlineTrackingParameters: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "utm_source_platform", "utm_creative_format", "utm_marketing_tactic"
    ]

    private static let onlineRedirectHosts: Set<String> = [
        "bit.ly", "lnkd.in", "ow.ly", "t.co", "tinyurl.com", "vertexaisearch.cloud.google.com"
    ]

    static func canonicalOnlinePublisherURL(_ url: URL) -> URL? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.user == nil, parts.password == nil,
              parts.percentEncodedQuery == nil || parts.queryItems?.allSatisfy({
                  onlineTrackingParameters.contains($0.name.lowercased())
              }) == true,
              let cleaned = safePublisherURL(url), let host = cleaned.host, !onlineRedirectHosts.contains(host) else {
            return nil
        }
        return cleaned
    }

    /// Only normalized public web links can survive transfer. A link is never fetched by this type.
    static func safePublisherURL(_ url: URL?) -> URL? {
        guard let url, url.baseURL == nil, url.absoluteString.utf8.count <= 16_384,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              parts.port == nil || parts.port == (scheme == "https" ? 443 : 80),
              let host = url.host(percentEncoded: true)?.lowercased(), Self.isPublicHost(host),
              !parts.path.contains("\\"), !parts.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        parts.scheme = scheme
        parts.percentEncodedHost = host
        parts.port = nil
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        guard let result = parts.url, result.absoluteString.utf8.count <= 4_096 else { return nil }
        return result
    }

    private static func isPublicHost(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.count >= 2, let suffix = labels.last,
              !["alt", "arpa", "example", "home", "internal", "invalid", "lan", "local", "localhost", "onion", "test"]
                .contains(suffix), (97...122).contains(suffix.utf8.first ?? 0) else { return false }
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    private static func validOptionalText(_ value: String?, upTo maximum: Int) -> Bool {
        value.map { validText($0, upTo: maximum) } ?? true
    }

    private static func validText(_ value: String, upTo maximum: Int) -> Bool {
        (1...maximum).contains(value.utf8.count) && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            value.unicodeScalars.allSatisfy { scalar in
                scalar.properties.generalCategory != .control || [9, 10, 13].contains(scalar.value)
            }
    }

    private static func isTitleScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: false
        default: true
        }
    }
}

private struct NearbyTextKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }

    static func validate<Key: CodingKey>(_ decoder: Decoder, keys: [Key]) throws {
        let fields = try decoder.container(keyedBy: Self.self)
        let allowed = Set(keys.map(\.stringValue))
        guard fields.allKeys.allSatisfy({ allowed.contains($0.stringValue) }) else { throw NearbySharedText.PayloadError.invalid }
    }
}

/// Keeps received copies independently of the recipient's own Ask history and saved web pages.
actor NearbySharedTextStore {
    static let shared = NearbySharedTextStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("NearbySharedText", isDirectory: true))

    struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let receivedAt: Date
        let content: NearbySharedText
    }

    enum StoreError: LocalizedError {
        case invalidFile, checksumMismatch, mismatchedOffer, full

        var errorDescription: String? {
            switch self {
            case .invalidFile: "The received text file is missing or unreadable."
            case .checksumMismatch: "The received text did not match its checksum."
            case .mismatchedOffer: "The received text did not match the approved offer."
            case .full: "Received Nearby text storage is full. Remove an item before receiving another."
            }
        }
    }

    private struct Stored: Codable {
        let receivedAt: Date
        let payload: Data
    }

    private struct Record {
        let item: Item
        let byteCount: Int
        let heading: String
        let body: String

        init(item: Item, byteCount: Int) {
            let content = item.content
            self.item = item
            self.byteCount = byteCount
            heading = Self.normalized([content.title, content.question ?? ""].joined(separator: "\n"))
            var sections = [content.answer ?? "", content.webText ?? ""]
            for citation in content.citations {
                sections.append(contentsOf: [citation.title, citation.origin, citation.excerpt ?? ""])
            }
            body = Self.normalized(sections.joined(separator: "\n"))
        }

        static func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                         locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    private static let maxRecordBytes = ((NearbySharedText.maximumBytes + 2) / 3) * 4 + 256
    private static let maxCount = 128
    private static let maxDiskBytes = 24 * 1_024 * 1_024
    private let directory: URL
    private var records: [String: Record]?

    init(directory: URL) {
        self.directory = directory
    }

    func install(from file: URL, digest: String, kind: NearbySharedText.Kind, expectedTitle: String? = nil) throws {
        guard Self.isDigest(digest) else { throw StoreError.invalidFile }
        try Task.checkCancellation()
        let payload = try Self.read(file, maximum: NearbySharedText.maximumBytes)
        guard Self.digest(payload) == digest else { throw StoreError.checksumMismatch }
        let content = try NearbySharedText.decode(payload)
        guard content.kind == kind, expectedTitle == nil || expectedTitle == content.title else {
            throw StoreError.mismatchedOffer
        }
        try loadRecords()
        let existing = records ?? [:]
        if existing[digest] != nil { return }

        let timestamp = Date()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let bytes = try encoder.encode(Stored(receivedAt: timestamp, payload: payload))
        let occupied = existing.values.reduce(0) { $0 + $1.byteCount }
        guard existing.count < Self.maxCount, bytes.count <= Self.maxRecordBytes,
              occupied <= Self.maxDiskBytes - bytes.count else { throw StoreError.full }

        try prepareDirectory()
        try Task.checkCancellation()
        let destination = path(digest)
        #if os(iOS)
        try bytes.write(to: destination, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: destination, options: .atomic)
        #endif
        records?[digest] = Record(item: Item(id: digest, receivedAt: timestamp, content: content), byteCount: bytes.count)
    }

    func items() throws -> [Item] {
        try loadRecords()
        return (records ?? [:]).values.map(\.item).sorted(by: Self.newer)
    }

    func search(_ query: String) throws -> [Item] {
        let text = String(query.unicodeScalars.prefix(256))
        let terms = Set(Record.normalized(text).split { !$0.isLetter && !$0.isNumber }.prefix(16).map(String.init))
        guard !terms.isEmpty else { return [] }
        try loadRecords()
        var results: [(score: Int, item: Item)] = []
        for record in (records ?? [:]).values {
            try Task.checkCancellation()
            let matches = terms.reduce(0) { count, term in
                if record.heading.contains(term) { return count + 3 }
                return count + (record.body.contains(term) ? 1 : 0)
            }
            if matches > 0 { results.append((matches, record.item)) }
        }
        return results.sorted { lhs, rhs in
            lhs.score == rhs.score ? Self.newer(lhs.item, rhs.item) : lhs.score > rhs.score
        }.map(\.item)
    }

    func remove(_ id: String) throws {
        guard Self.isDigest(id), try directoryExists() else { return }
        do {
            try FileManager.default.removeItem(at: path(id))
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            // Already removed.
        }
        records?[id] = nil
    }

    private func loadRecords() throws {
        guard records == nil else { return }
        guard try directoryExists() else { records = [:]; return }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                options: [.skipsHiddenFiles])
        var result: [String: Record] = [:]
        var occupied = 0
        for file in files {
            try Task.checkCancellation()
            if result.count == Self.maxCount { break }
            let id = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "json", Self.isDigest(id),
                  let bytes = try? Self.read(file, maximum: Self.maxRecordBytes),
                  occupied <= Self.maxDiskBytes - bytes.count,
                  let stored = try? JSONDecoder().decode(Stored.self, from: bytes),
                  stored.receivedAt.timeIntervalSinceReferenceDate.isFinite, Self.digest(stored.payload) == id,
                  let content = try? NearbySharedText.decode(stored.payload) else { continue }
            result[id] = Record(item: Item(id: id, receivedAt: stored.receivedAt, content: content), byteCount: bytes.count)
            occupied += bytes.count
        }
        records = result
    }

    private func prepareDirectory() throws {
        if try !directoryExists() {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        guard try directoryExists() else { throw StoreError.invalidFile }
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    private func directoryExists() throws -> Bool {
        guard directory.isFileURL else { throw StoreError.invalidFile }
        do {
            let properties = try URL(fileURLWithPath: directory.path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard properties.isDirectory == true, properties.isSymbolicLink == false else { throw StoreError.invalidFile }
            return true
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            return false
        }
    }

    private func path(_ digest: String) -> URL {
        directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    private static func read(_ file: URL, maximum: Int) throws -> Data {
        guard file.isFileURL else { throw StoreError.invalidFile }
        let url = URL(fileURLWithPath: file.path)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
              let size = values.fileSize, (1...maximum).contains(size) else { throw StoreError.invalidFile }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard let bytes = try input.read(upToCount: maximum + 1), bytes.count == size else { throw StoreError.invalidFile }
        return bytes
    }

    private static func newer(_ lhs: Item, _ rhs: Item) -> Bool {
        lhs.receivedAt == rhs.receivedAt ? lhs.id < rhs.id : lhs.receivedAt > rhs.receivedAt
    }

    private static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
