// Desktop kit wire compatibility is implemented from the MIT desktop sharing gate.
import CryptoKit
import Foundation
import Security

final class DesktopKitConnection: Sendable {
    struct Catalog: Decodable, Sendable {
        let name: String
        let books: [Part]
        let map: Part?
    }

    struct Part: Decodable, Identifiable, Sendable {
        let id: String
        let title: String
        let files: [Asset]
        let areas: [[Double]]?
        let day: String?

        var mapAreas: [RoutingPack.Bounds] {
            let mercatorLimit = 85.05112878
            return (areas ?? []).prefix(128).flatMap { values -> [RoutingPack.Bounds] in
                guard values.count == 4, (-90...90).contains(values[1]), (-90...90).contains(values[3]) else { return [] }
                let area = RoutingPack.Bounds(west: values[0], south: max(-mercatorLimit, values[1]),
                                              east: values[2], north: min(mercatorLimit, values[3]))
                guard area.isValid else { return [] }
                if area.west < area.east { return [area] }
                return [
                    RoutingPack.Bounds(west: area.west, south: area.south, east: 180, north: area.north),
                    RoutingPack.Bounds(west: -180, south: area.south, east: area.east, north: area.north)
                ].filter(\.isValid)
            }
        }
    }

    struct Asset: Decodable, Identifiable, Sendable {
        let path: String
        let bytes: Int64
        let sha256: String?

        var id: String { path }
        var filename: String { String(path.split(separator: "/").last ?? "") }

        fileprivate var isMap: Bool { path == "downloads/maps/tiles/basemap.pmtiles" }

        fileprivate var isBook: Bool {
            guard path.hasPrefix("downloads/library/") else { return false }
            let name = String(path.dropFirst("downloads/library/".count))
            return name.utf8.count <= 240 && name.range(
                of: #"^[A-Za-z0-9][A-Za-z0-9._-]*\.zim$"#, options: .regularExpression
            ) != nil
        }

        fileprivate var isValid: Bool {
            guard bytes > 0, isBook || isMap else { return false }
            if let sha256 {
                return RegionalBundleManifest.isSHA256(sha256)
            }
            return isMap
        }
    }

    enum ConnectionError: LocalizedError {
        case invalidLink, rejected, invalidResponse, invalidAsset, sizeMismatch, checksumMismatch, insufficientStorage, copyInProgress
        case mapRangesUnavailable, invalidDiscoveredAddress, unverifiedDesktop
        case notesEditingDisabled, notesTooLarge, placesEditingDisabled

        var errorDescription: String? {
            switch self {
            case .invalidLink: "Use a current pairing link from Share with family on the desktop kit."
            case .rejected: "The desktop kit refused the connection. Check that sharing is on and use its current pairing link."
            case .invalidResponse: "The desktop kit returned an invalid response."
            case .invalidAsset: "The desktop kit did not provide valid verification details for this file."
            case .sizeMismatch: "The copy does not match the size listed by the desktop kit."
            case .checksumMismatch: "The copy does not match the checksum listed by the desktop kit."
            case .insufficientStorage: "Free up storage before copying this file."
            case .copyInProgress: "This file is already being copied."
            case .mapRangesUnavailable: "This desktop kit can’t verify individual map ranges. Reconnect after updating the desktop kit, or copy the full basemap."
            case .invalidDiscoveredAddress: "This desktop kit did not advertise a usable local address."
            case .unverifiedDesktop: "The desktop kit did not match the invitation. Use its current pairing QR code."
            case .notesEditingDisabled, .placesEditingDisabled: "The desktop kit refused the edit. Ask the host to enable family editing in Share with family."
            case .notesTooLarge: "Desktop notes must fit within 100,000 characters and a 1 MB save."
            }
        }
    }

    private static let rangeSize: Int64 = 16 * 1024 * 1024

    private let endpoint: URL
    private let key: String
    private let session: URLSession
    let draftIdentity: String

    private init(endpoint: URL, key: String, session: URLSession, pin: Data) {
        self.endpoint = endpoint
        self.key = key
        self.session = session
        draftIdentity = pin.map { String(format: "%02x", $0) }.joined()
    }

    deinit {
        session.invalidateAndCancel()
    }

    static func pair(link: String, deviceName: String = "Tinfoil Kit for iPhone") async throws -> DesktopKitConnection {
        try await pair(invitation: Invitation(link), deviceName: deviceName)
    }

    static func pair(invitation: Invitation, discoveredAddress: URL? = nil,
                     deviceName: String = "Tinfoil Kit for iPhone") async throws -> DesktopKitConnection {
        let origin = try invitation.pairingOrigin(discoveredAddress: discoveredAddress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        configuration.allowsCellularAccess = false
        let delegate = PinnedSession(host: origin.host, pin: invitation.pin)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        do {
            var request = URLRequest(url: origin.url.appendingPathComponent("_kit/join"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(
                PairingRequest(code: invitation.code, name: String(deviceName.prefix(80)))
            )
            let data = try await read(request, through: session, limit: 8 * 1024)
            let result = try JSONDecoder().decode(PairingResponse.self, from: data)
            guard result.key.utf8.count <= 128,
                  result.key.range(of: #"^tk_[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
                throw ConnectionError.invalidResponse
            }
            return DesktopKitConnection(endpoint: origin.url, key: result.key, session: session, pin: invitation.pin)
        } catch {
            session.invalidateAndCancel()
            if delegate.rejectedServerTrust { throw ConnectionError.unverifiedDesktop }
            throw error
        }
    }

    func catalog() async throws -> Catalog {
        let data = try await Self.read(request("data/files"), through: session, limit: 2 * 1024 * 1024)
        let decoded = try JSONDecoder().decode(Catalog.self, from: data)
        var identifiers = Set<String>()
        let books = decoded.books.compactMap { part -> Part? in
            let files = part.files.filter { $0.isBook && $0.isValid }
            guard !files.isEmpty, identifiers.insert(part.id).inserted else { return nil }
            return Part(id: part.id, title: part.title, files: files, areas: nil, day: nil)
        }
        let map = decoded.map.flatMap { part -> Part? in
            let files = part.files.filter { $0.isMap && $0.isValid }
            guard files.count == 1 else { return nil }
            return Part(id: part.id, title: part.title, files: files, areas: part.areas, day: part.day)
        }
        return Catalog(name: decoded.name, books: books, map: map)
    }

    func householdCopy(current: HouseholdSnapshot) async throws -> DesktopHouseholdFiles.SharedCopy {
        async let notes = Self.read(request("data/notes"), through: session,
                                    limit: DesktopHouseholdFiles.maxSharedNotesBytes)
        async let places = Self.read(request("data/places"), through: session,
                                     limit: DesktopHouseholdFiles.maxPlacesBytes)
        return try await DesktopHouseholdFiles.SharedCopy(notesResponse: notes, placesResponse: places, current: current)
    }

    struct SharedNotes: Codable, Equatable, Sendable {
        let text: String
        let version: String

        private static let maximumCharacters = 100_000

        init(response: Data) throws {
            let decoded = try JSONDecoder().decode(Self.self, from: response)
            guard decoded.text.unicodeScalars.count <= Self.maximumCharacters,
                  decoded.version.isEmpty ||
                  decoded.version.range(of: #"^[0-9a-f]{16}$"#, options: .regularExpression) != nil else {
                throw ConnectionError.invalidResponse
            }
            self = decoded
        }

        func saveBody(text: String) throws -> Data {
            guard text.unicodeScalars.count <= Self.maximumCharacters else { throw ConnectionError.notesTooLarge }
            let body = try JSONEncoder().encode(Self(text: text, version: version))
            guard body.count <= 1_000_000 else { throw ConnectionError.notesTooLarge }
            return body
        }

        func matches(_ draft: String) -> Bool {
            text.utf8.elementsEqual(draft.utf8)
        }

        private init(text: String, version: String) {
            self.text = text
            self.version = version
        }
    }

    enum NotesSaveResult {
        case saved(SharedNotes)
        case conflict(SharedNotes)
    }

    func sharedNotes() async throws -> SharedNotes {
        let data = try await Self.read(request("data/notes"), through: session,
                                       limit: DesktopHouseholdFiles.maxSharedNotesBytes)
        return try SharedNotes(response: data)
    }

    func saveSharedNotes(_ text: String, basedOn notes: SharedNotes) async throws -> NotesSaveResult {
        var request = request("data/notes")
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try notes.saveBody(text: text)
        let (data, status) = try await Self.readResponse(request, through: session,
            limit: DesktopHouseholdFiles.maxSharedNotesBytes, additionalStatuses: [403, 409])
        guard status != 403 else { throw ConnectionError.notesEditingDisabled }
        let updated = try SharedNotes(response: data)
        if status == 409 && !updated.matches(text) { return .conflict(updated) }
        return .saved(updated)
    }

    enum PlacesEditResult {
        case saved(HouseholdSnapshot)
        case changed(HouseholdSnapshot)
    }

    func sharedPlaces() async throws -> HouseholdSnapshot {
        let data = try await Self.read(request("data/places"), through: session,
                                       limit: DesktopHouseholdFiles.maxPlacesBytes)
        return try DesktopHouseholdFiles.sharedPlaces(data)
    }

    func saveSharedPin(_ pin: HouseholdPlace, replacing previous: HouseholdPlace?) async throws -> PlacesEditResult {
        let id = DesktopHouseholdFiles.desktopID(for: pin)
        guard (previous.map({ DesktopHouseholdFiles.desktopID(for: $0) }) ?? id) == id else {
            throw ConnectionError.invalidResponse
        }
        let body = try DesktopHouseholdFiles.pinEditBody(pin)
        let latest = try await sharedPlaces()
        let current = latest.pins.first { DesktopHouseholdFiles.desktopID(for: $0) == id }
        if DesktopHouseholdFiles.representsSamePin(current, pin) { return .saved(latest) }
        guard DesktopHouseholdFiles.representsSamePin(current, previous) else { return .changed(latest) }
        return try await writePlaces("data/places/pins/" + id, method: "PUT", body: body)
    }

    func removeSharedPin(_ pin: HouseholdPlace) async throws -> PlacesEditResult {
        let id = DesktopHouseholdFiles.desktopID(for: pin)
        let latest = try await sharedPlaces()
        guard let current = latest.pins.first(where: { DesktopHouseholdFiles.desktopID(for: $0) == id }) else {
            return .saved(latest)
        }
        guard DesktopHouseholdFiles.representsSamePin(current, pin) else { return .changed(latest) }
        return try await writePlaces("data/places/pins/" + id, method: "DELETE")
    }

    func saveSharedHome(_ home: HouseholdPlace, replacing previous: HouseholdPlace?) async throws -> PlacesEditResult {
        let body = try DesktopHouseholdFiles.homeEditBody(home)
        let latest = try await sharedPlaces()
        if DesktopHouseholdFiles.representsSameHome(latest.home, home) {
            return .saved(latest)
        }
        guard DesktopHouseholdFiles.representsSameHome(latest.home, previous) else { return .changed(latest) }
        return try await writePlaces("data/places/home", method: "PUT", body: body)
    }

    private func writePlaces(_ path: String, method: String, body: Data? = nil) async throws -> PlacesEditResult {
        var request = request(path)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, status) = try await Self.readResponse(request, through: session,
            limit: DesktopHouseholdFiles.maxPlacesBytes, additionalStatuses: [403])
        guard status != 403 else { throw ConnectionError.placesEditingDisabled }
        return .saved(try DesktopHouseholdFiles.sharedPlaces(data))
    }

    func download(
        _ asset: Asset, to destination: URL, progress: (@Sendable (Int64, Int64) -> Void)? = nil
    ) async throws {
        guard asset.isValid, destination.isFileURL else { throw ConnectionError.invalidAsset }
        var downloadRequest = request("data/files/" + asset.path)
        downloadRequest.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if asset.bytes > Self.rangeSize,
           let validator = try await rangeValidator(for: downloadRequest, size: asset.bytes),
           let pin = (session.delegate as? PinnedSession)?.pin {
            let identity = [
                endpoint.absoluteString, pin.base64EncodedString(), asset.path
            ]
            let key = SHA256.hash(data: try JSONEncoder().encode(identity))
                .map { String(format: "%02x", $0) }.joined()
            let checkpoint = try CopyCheckpoint(key: key, asset: asset, validator: validator)
            defer { checkpoint.release() }
            do {
                try await downloadRanges(downloadRequest, size: asset.bytes, validator: validator,
                                         checkpoint: checkpoint, progress: progress)
                try finishCopy(checkpoint.file, asset: asset, to: destination)
                checkpoint.discard()
            } catch ConnectionError.checksumMismatch {
                checkpoint.discard()
                throw ConnectionError.checksumMismatch
            } catch ConnectionError.invalidResponse {
                checkpoint.discard()
                throw ConnectionError.invalidResponse
            }
            return
        }
        try Self.checkStorage(for: asset.bytes, in: destination.deletingLastPathComponent())
        let monitor = DownloadMonitor(expectedBytes: asset.bytes, progress: progress)
        let (file, response) = try await session.download(for: downloadRequest, delegate: monitor)
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.validate(response)
        try finishCopy(file, asset: asset, to: destination)
    }

    func copyMapArea(
        _ part: Part, bounds: RoutingPack.Bounds, to destination: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        guard let asset = part.files.first, asset.isMap, asset.isValid, destination.isFileURL,
              bounds.isValid, bounds.west < bounds.east,
              part.mapAreas.contains(where: {
                  $0.west <= bounds.west && $0.east >= bounds.east && $0.south <= bounds.south && $0.north >= bounds.north
              }) else { throw ConnectionError.invalidAsset }

        var request = request("data/files/" + asset.path)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        guard let validator = try await rangeValidator(for: request, size: asset.bytes) else {
            throw ConnectionError.mapRangesUnavailable
        }
        let sourceRequest = request
        let archive = PMTileArchive { offset, count in
            guard let start = Int64(exactly: offset), count > 0, Int64(count) <= asset.bytes,
                  start <= asset.bytes - Int64(count) else { throw ConnectionError.invalidResponse }
            let end = start + Int64(count) - 1
            var range = sourceRequest
            range.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            range.setValue(validator.value, forHTTPHeaderField: "If-Range")
            let chunk = try await self.downloadRange(range, length: Int64(count),
                contentRange: "bytes \(start)-\(end)/\(asset.bytes)", validator: validator)
            defer { try? FileManager.default.removeItem(at: chunk) }
            return try Data(contentsOf: chunk)
        }
        try await withTaskCancellationHandler {
            try await PMTileSubset.write(from: archive, bounds: bounds, to: destination, progress: progress)
        } onCancel: {
            Task { await archive.cancelPendingReads() }
        }
    }

    private func finishCopy(_ file: URL, asset: Asset, to destination: URL) throws {
        guard RegionalDownloadState.regularSize(file) == asset.bytes else { throw ConnectionError.sizeMismatch }
        if let digest = asset.sha256 {
            let hashed = try RegionalDownloadState.hash(file, byteCount: asset.bytes)
            guard RegionalDownloadState.hex(hashed) == digest.lowercased() else { throw ConnectionError.checksumMismatch }
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private static func checkStorage(for bytes: Int64, in directory: URL) throws {
        let capacity = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let capacity, capacity < bytes { throw ConnectionError.insufficientStorage }
    }

    private struct RangeValidator: Codable, Equatable {
        let header: String
        let value: String
    }

    private func rangeValidator(for request: URLRequest, size: Int64) async throws -> RangeValidator? {
        var head = request
        head.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: head, delegate: session.delegate as? PinnedSession)
        guard let http = response as? HTTPURLResponse else { throw ConnectionError.invalidResponse }
        if http.statusCode == 405 || http.statusCode == 501 { return nil }
        try Self.validate(http)
        guard http.expectedContentLength == size else { throw ConnectionError.sizeMismatch }
        guard http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes" else { return nil }
        if let tag = http.value(forHTTPHeaderField: "ETag"), tag.first == "\"", tag.last == "\"", tag.count > 2 {
            return RangeValidator(header: "ETag", value: tag)
        }
        if let modified = http.value(forHTTPHeaderField: "Last-Modified"), !modified.isEmpty {
            return RangeValidator(header: "Last-Modified", value: modified)
        }
        return nil
    }

    private final class CopyCheckpoint {
        private struct Record: Codable, Equatable {
            let size: Int64
            let digest: String?
            let validator: RangeValidator
            var committed: Int64
        }

        private static let lock = NSLock()
        private static var activeKeys: Set<String> = []
        private let key: String
        private let directory: URL
        private var record: Record
        var file: URL { directory.appendingPathComponent("partial") }
        private var marker: URL { directory.appendingPathComponent("checkpoint.json") }
        var committed: Int64 { record.committed }

        init(key: String, asset: Asset, validator: RangeValidator) throws {
            guard Self.lock.withLock({ Self.activeKeys.insert(key).inserted }) else {
                throw ConnectionError.copyInProgress
            }
            self.key = key
            directory = URL.cachesDirectory.appendingPathComponent("TinfoilKit/DesktopCopies", isDirectory: true)
                .appendingPathComponent(key, isDirectory: true)
            record = Record(size: asset.bytes, digest: asset.sha256, validator: validator, committed: 0)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if let markerSize = RegionalDownloadState.regularSize(marker), markerSize < 8_192,
                   let data = try? Data(contentsOf: marker),
                   let saved = try? JSONDecoder().decode(Record.self, from: data),
                   saved.size == record.size, saved.digest == record.digest, saved.validator == validator,
                   (0...saved.size).contains(saved.committed),
                   let actual = RegionalDownloadState.regularSize(file), actual >= saved.committed,
                   actual <= saved.size {
                    record = saved
                } else {
                    try? FileManager.default.removeItem(at: marker)
                    if FileManager.default.fileExists(atPath: file.path) {
                        try FileManager.default.removeItem(at: file)
                    }
                    guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try save()
                }
            } catch {
                release()
                throw error
            }
        }

        func commit(_ offset: Int64, writer: FileHandle) throws {
            try writer.synchronize()
            record.committed = offset
            try save()
        }

        private func save() throws {
            try JSONEncoder().encode(record).write(to: marker, options: .atomic)
        }

        func discard() {
            try? FileManager.default.removeItem(at: directory)
        }

        func release() {
            _ = Self.lock.withLock { Self.activeKeys.remove(key) }
        }
    }

    private func downloadRanges(
        _ request: URLRequest, size: Int64, validator: RangeValidator,
        checkpoint: CopyCheckpoint, progress: (@Sendable (Int64, Int64) -> Void)?
    ) async throws {
        let writer = try FileHandle(forWritingTo: checkpoint.file)
        defer { try? writer.close() }
        var offset = checkpoint.committed
        // Bytes written before an interruption are reusable only after their checkpoint is saved.
        try writer.truncate(atOffset: UInt64(offset))
        try writer.seek(toOffset: UInt64(offset))
        let missing = size - offset
        let scratch = min(Self.rangeSize, missing)
        let (required, overflow) = missing.addingReportingOverflow(scratch)
        try Self.checkStorage(for: overflow ? Int64.max : required, in: checkpoint.file.deletingLastPathComponent())
        progress?(offset, size)

        while offset < size {
            try Task.checkCancellation()
            let length = min(Self.rangeSize, size - offset)
            let end = offset + length - 1
            var range = request
            range.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            range.setValue(validator.value, forHTTPHeaderField: "If-Range")
            let chunk = try await downloadRange(range, length: length,
                                                contentRange: "bytes \(offset)-\(end)/\(size)", validator: validator)
            do {
                defer { try? FileManager.default.removeItem(at: chunk) }
                let reader = try FileHandle(forReadingFrom: chunk)
                defer { try? reader.close() }
                while let block = try reader.read(upToCount: 1024 * 1024), !block.isEmpty {
                    try Task.checkCancellation()
                    try writer.write(contentsOf: block)
                }
            }
            offset += length
            try checkpoint.commit(offset, writer: writer)
            progress?(offset, size)
        }
    }

    private func downloadRange(
        _ request: URLRequest, length: Int64, contentRange: String, validator: RangeValidator
    ) async throws -> URL {
        var retries = 0
        while true {
            try Task.checkCancellation()
            do {
                let monitor = DownloadMonitor(expectedBytes: length, progress: nil)
                let (file, response) = try await session.download(for: request, delegate: monitor)
                guard let http = response as? HTTPURLResponse, http.statusCode == 206,
                      http.value(forHTTPHeaderField: "Content-Range") == contentRange,
                      http.value(forHTTPHeaderField: "Content-Encoding").map({ $0.lowercased() == "identity" }) ?? true,
                      http.value(forHTTPHeaderField: validator.header) == validator.value,
                      RegionalDownloadState.regularSize(file) == length else {
                    try? FileManager.default.removeItem(at: file)
                    throw ConnectionError.invalidResponse
                }
                return file
            } catch let error as URLError where retries < 3 && [
                .networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost
            ].contains(error.code) {
                retries += 1
                try await Task.sleep(for: .seconds(retries))
            }
        }
    }

    private func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return request
    }

    private static func read(_ request: URLRequest, through session: URLSession, limit: Int) async throws -> Data {
        try await readResponse(request, through: session, limit: limit).0
    }

    private static func readResponse(
        _ request: URLRequest, through session: URLSession, limit: Int, additionalStatuses: Set<Int> = []
    ) async throws -> (Data, Int) {
        // The async byte stream uses a task delegate for its authentication challenge.
        let (bytes, response) = try await session.bytes(for: request, delegate: session.delegate as? PinnedSession)
        guard let http = response as? HTTPURLResponse else { throw ConnectionError.invalidResponse }
        if !additionalStatuses.contains(http.statusCode) { try validate(http) }
        guard response.expectedContentLength <= limit else { throw ConnectionError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw ConnectionError.invalidResponse }
            data.append(byte)
        }
        return (data, http.statusCode)
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw ConnectionError.invalidResponse }
        guard !(400...499).contains(http.statusCode) else { throw ConnectionError.rejected }
        guard http.statusCode == 200 else { throw ConnectionError.invalidResponse }
    }

    private struct PairingRequest: Encodable {
        let code: String
        let name: String
    }

    private struct PairingResponse: Decodable {
        let key: String
    }

    struct Invitation {
        let endpoint: URL
        let host: String
        let code: String
        let pin: Data

        func pairingOrigin(discoveredAddress: URL?) throws -> (url: URL, host: String) {
            guard let discoveredAddress else { return (endpoint, host) }
            guard let parts = URLComponents(url: discoveredAddress, resolvingAgainstBaseURL: false),
                  parts.scheme == "https", let advertisedHost = parts.host,
                  Self.isLocalIPv4(advertisedHost, allowsLoopback: false),
                  let port = parts.port, (1...65535).contains(port),
                  parts.user == nil, parts.password == nil, parts.percentEncodedQuery == nil,
                  parts.fragment == nil, parts.percentEncodedPath.isEmpty else {
                throw ConnectionError.invalidDiscoveredAddress
            }
            return (discoveredAddress, advertisedHost)
        }

        init(_ raw: String) throws {
            let link = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard link.utf8.count <= 512, var parts = URLComponents(string: link),
                  parts.scheme == "http" || parts.scheme == "https",
                  let host = parts.host, Self.isLocalHost(host),
                  let port = parts.port, (1...65535).contains(port),
                  parts.user == nil, parts.password == nil, parts.fragment == nil,
                  parts.path == "/" || parts.path.isEmpty,
                  let items = parts.queryItems, items.count == 2,
                  let code = items.first(where: { $0.name == "code" })?.value,
                  code.range(of: #"^[A-Za-z0-9]{6,64}$"#, options: .regularExpression) != nil,
                  let pinText = items.first(where: { $0.name == "pin" })?.value,
                  pinText.range(of: #"^[A-Za-z0-9_-]{43}$"#, options: .regularExpression) != nil,
                  let pin = Data(base64Encoded: pinText.replacingOccurrences(of: "-", with: "+")
                    .replacingOccurrences(of: "_", with: "/") + "="), pin.count == 32 else {
                throw ConnectionError.invalidLink
            }

            parts.scheme = "https"
            parts.query = nil
            parts.path = ""
            guard let endpoint = parts.url else { throw ConnectionError.invalidLink }
            self.endpoint = endpoint
            self.host = host
            self.code = code
            self.pin = pin
        }

        private static func isLocalIPv4(_ host: String, allowsLoopback: Bool = true) -> Bool {
            let fields = host.split(separator: ".", omittingEmptySubsequences: false)
            let octets = fields.compactMap { UInt8($0) }
            guard fields.count == 4, octets.count == 4,
                  zip(fields, octets).allSatisfy({ $0 == String($1) }) else { return false }
            let first = octets[0], second = octets[1]
            return first == 10 || (allowsLoopback && first == 127) || (first == 172 && (16...31).contains(second))
                || (first == 192 && second == 168) || (first == 169 && second == 254)
                || (first == 100 && (64...127).contains(second))
        }

        private static func isLocalHost(_ host: String) -> Bool {
            if isLocalIPv4(host) { return true }
            let label = #"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"#
            guard host.range(of: "^\(label)(?:\\.\(label))*$", options: .regularExpression) != nil else { return false }
            let localSuffixes = [".local", ".lan", ".home", ".internal", ".localdomain", ".home.arpa", ".fritz.box", ".ts.net"]
            return !host.contains(".") || localSuffixes.contains { host.lowercased().hasSuffix($0) }
        }
    }

    private final class PinnedSession: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let host: String
        let pin: Data
        private let trustLock = NSLock()
        private var rejectedTrust = false

        var rejectedServerTrust: Bool { trustLock.withLock { rejectedTrust } }

        init(host: String, pin: Data) {
            self.host = host
            self.pin = pin
        }

        func urlSession(
            _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let space = challenge.protectionSpace
            guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  space.host.caseInsensitiveCompare(host) == .orderedSame,
                  let trust = space.serverTrust,
                  let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first, let publicKey = SecCertificateCopyKey(leaf),
                  let attributes = SecKeyCopyAttributes(publicKey) as? [String: Any],
                  attributes[kSecAttrKeyType as String] as? String == kSecAttrKeyTypeECSECPrimeRandom as String,
                  attributes[kSecAttrKeySizeInBits as String] as? Int == 256,
                  let encoded = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
                  encoded.count == 65, encoded.first == 4 else {
                trustLock.withLock { rejectedTrust = true }
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }

            // RFC 5480 SubjectPublicKeyInfo for an uncompressed P-256 public key.
            let header: [UInt8] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE,
                                   0x3D, 0x02, 0x01, 0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D,
                                   0x03, 0x01, 0x07, 0x03, 0x42, 0x00]
            guard Data(SHA256.hash(data: Data(header) + encoded)) == pin else {
                trustLock.withLock { rejectedTrust = true }
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private final class DownloadMonitor: NSObject, URLSessionDownloadDelegate {
        let expectedBytes: Int64
        let progress: (@Sendable (Int64, Int64) -> Void)?

        init(expectedBytes: Int64, progress: (@Sendable (Int64, Int64) -> Void)?) {
            self.expectedBytes = expectedBytes
            self.progress = progress
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
        ) {
            guard totalBytesWritten <= expectedBytes, totalBytesExpectedToWrite <= expectedBytes else {
                downloadTask.cancel()
                return
            }
            progress?(totalBytesWritten, expectedBytes)
        }
    }
}
