import Foundation
import Network

struct NearbyPrivateOffer: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case archive, ask, web, onlineAnswer

        var version: NearbyPrivateInvitation.Version {
            switch self {
            case .archive: .archive
            case .ask, .web: .savedText
            case .onlineAnswer: .onlineAnswer
            }
        }
    }

    static let maximumTextBytes = 512 * 1_024

    let id: UUID
    let title: String
    let byteCount: Int
    let sha256: String
    let kind: Kind

    init?(id: UUID = UUID(), title: String, byteCount: Int, sha256: String, kind: Kind = .archive) {
        guard kind == .archive || byteCount <= Self.maximumTextBytes,
              !title.isEmpty, title.utf8.count <= 160,
              title == title.trimmingCharacters(in: .whitespacesAndNewlines),
              title.unicodeScalars.allSatisfy(Self.isTitleScalar),
              NearbyPublicManifest(id: "private-archive", byteCount: byteCount, sha256: sha256) != nil else { return nil }
        self.id = id
        self.title = title
        self.byteCount = byteCount
        self.sha256 = sha256
        self.kind = kind
    }

    private static func isTitleScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: false
        default: true
        }
    }

    private enum CodingKeys: String, CodingKey { case id, title, byteCount, sha256, kind }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let id = try fields.decode(UUID.self, forKey: .id)
        let title = try fields.decode(String.self, forKey: .title)
        let byteCount = try fields.decode(Int.self, forKey: .byteCount)
        let sha256 = try fields.decode(String.self, forKey: .sha256)
        let kind = try fields.decodeIfPresent(Kind.self, forKey: .kind) ?? .archive
        guard let offer = Self(id: id, title: title, byteCount: byteCount, sha256: sha256, kind: kind) else {
            throw NearbyPrivateTransferError.invalidMessage
        }
        self = offer
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(title, forKey: .title)
        try fields.encode(byteCount, forKey: .byteCount)
        try fields.encode(sha256, forKey: .sha256)
        if kind != .archive { try fields.encode(kind, forKey: .kind) }
    }
}

enum NearbyPrivateEvent: Equatable {
    case waiting
    case progress(Int, Int)
    case completed
    case declined
    case failed(String)
}

enum NearbyPrivateTransferError: LocalizedError, Equatable {
    case invalidInvitation, alreadyStarted, peerUnavailable, connectionLost, invalidMessage
    case declined, receiverFailed, expired, changedSource, insufficientStorage

    var errorDescription: String? {
        switch self {
        case .invalidInvitation: "This invitation does not match the private transfer."
        case .alreadyStarted: "This private transfer has already started."
        case .peerUnavailable: "The verified peer could not be reached. Keep both devices nearby with Tinfoil Kit open."
        case .connectionLost: "The link to the verified peer was interrupted."
        case .invalidMessage: "The verified peer sent an invalid transfer message."
        case .declined: "The recipient declined the offer."
        case .receiverFailed: "The recipient could not verify or save the item."
        case .expired: "This private transfer expired. Start a new transfer to share the item."
        case .changedSource: "The selected item changed or could not be read. Select it again."
        case .insufficientStorage: "There isn’t enough free storage to receive this item."
        }
    }

    var retryable: Bool { self == .peerUnavailable || self == .connectionLost }
}

private enum NearbyPrivateWire {
    static let serviceType = "_tfk-offer._tcp"
    static let domain = "local."
    static let maximumOfferBytes = 1_024
    static let idleLifetime: Duration = .seconds(900)
    static let approvalTime: Duration = .seconds(90)
    static let installTime: Duration = .seconds(120)
    static let completionGrace: Duration = .seconds(30)

    enum Code: UInt8 {
        case ready = 1, resume, declined, stored, failed, end, received, noSpace
        var data: Data { Data([rawValue]) }
    }

    static func encoded(_ offer: NearbyPrivateOffer) throws -> Data {
        let body = try JSONEncoder().encode(offer)
        guard body.count <= maximumOfferBytes else { throw NearbyPrivateTransferError.invalidMessage }
        return data(UInt32(body.count)) + body
    }

    static func data<T: FixedWidthInteger>(_ value: T) -> Data {
        var bigEndian = value.bigEndian
        return withUnsafeBytes(of: &bigEndian) { Data($0) }
    }

    static func integer<T: FixedWidthInteger>(_ bytes: Data, as type: T.Type) -> T {
        bytes.reduce(0) { ($0 << 8) | T($1) }
    }
}

/// Created by the person receiving an archive. At most one sender and one offer can be approved.
@MainActor
final class NearbyPrivateReceiverSession {
    let invitation: NearbyPrivateInvitation

    private let listener: NWListener
    private let pin: PeerPin
    private let staging: URL
    private let files: NearbyArchiveFiles
    private let approvalTimeout: Duration
    private let idleTimeout: Duration
    private let approve: @MainActor (NearbyPrivateOffer) async -> Bool
    private let install: @MainActor (NearbyPrivateOffer, URL) async throws -> Void
    private let event: @MainActor (NearbyPrivateEvent) -> Void
    private var offered: NearbyPrivateOffer?
    private var approved = false
    private var admitted = false
    private var stored = false
    private var closed = false
    private var leaseDeadline: ContinuousClock.Instant
    private var link: NearbyPrivateLink?
    private var serving: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var approvalExpiry: Task<Void, Never>?
    private var storedExpiry: Task<Void, Never>?

    init(directory: URL, version: NearbyPrivateInvitation.Version = .archive, approvalTimeout: Duration? = nil, idleTimeout: Duration? = nil,
         approve: @escaping @MainActor (NearbyPrivateOffer) async -> Bool,
         install: @escaping @MainActor (NearbyPrivateOffer, URL) async throws -> Void,
         event: @escaping @MainActor (NearbyPrivateEvent) -> Void) throws {
        let identity = try NearbyPrivateTLS.Identity()
        let service = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        guard let invitation = NearbyPrivateInvitation(role: .receiver, service: service, fingerprint: identity.fingerprint, version: version) else {
            throw NearbyPrivateTransferError.invalidInvitation
        }
        self.invitation = invitation
        self.staging = directory.appendingPathComponent(service, isDirectory: true)
        self.files = NearbyArchiveFiles(directory: staging)
        self.approvalTimeout = approvalTimeout ?? NearbyPrivateWire.approvalTime
        self.idleTimeout = idleTimeout ?? NearbyPrivateWire.idleLifetime
        self.leaseDeadline = .now + self.idleTimeout
        self.approve = approve
        self.install = install
        self.event = event
        let pin = PeerPin()
        self.pin = pin
        let parameters = NearbyPrivateTLS.listenerParameters(identity: identity, expectedPeer: { pin.value })
        self.listener = try NWListener(using: parameters)
        listener.service = .init(name: service, type: NearbyPrivateWire.serviceType, domain: NearbyPrivateWire.domain)
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                Task { @MainActor in
                    guard let self, !self.closed else { return }
                    self.event(.waiting)
                }
            case .failed:
                Task { @MainActor in
                    self?.finish(.failed(NearbyPrivateTransferError.peerUnavailable.localizedDescription))
                }
            default: break
            }
        }
        listener.start(queue: .main)
        expiry = Task { @MainActor [weak self] in
            while let deadline = self?.leaseDeadline {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                guard let self, !self.closed else { return }
                if self.leaseDeadline <= .now {
                    self.expire()
                    return
                }
            }
        }
    }

    deinit {
        expiry?.cancel()
        approvalExpiry?.cancel()
        storedExpiry?.cancel()
        listener.cancel()
    }

    func pinSender(_ invitation: NearbyPrivateInvitation) throws {
        guard !closed, invitation.role == .sender, invitation.service == self.invitation.service,
              invitation.version == self.invitation.version,
              invitation.fingerprint != self.invitation.fingerprint, pin.setIfUnset(invitation.fingerprint) else {
            throw NearbyPrivateTransferError.invalidInvitation
        }
    }

    func cancel() { finish(nil) }

    private func expire() {
        finish(stored ? .completed : .failed(NearbyPrivateTransferError.expired.localizedDescription))
    }

    private func accept(_ connection: NWConnection) {
        guard !closed, pin.value != nil, link == nil else { connection.cancel(); return }
        let link = NearbyPrivateLink(connection)
        self.link = link
        serving = Task { @MainActor [weak self] in
            guard let self else { link.close(); return }
            defer {
                link.close()
                self.link = nil
                self.serving = nil
            }
            await self.receive(on: link)
        }
    }

    private func receive(on link: NearbyPrivateLink) async {
        guard await link.connect(), !closed, let offer = await readOffer(on: link) else { return }

        do {
            guard !closed, offered == nil || offered == offer else { return }
            if offered == nil {
                offered = offer
                approvalExpiry = Task { @MainActor [weak self, approvalTimeout] in
                    do { try await Task.sleep(for: approvalTimeout) }
                    catch { return }
                    self?.expire()
                }
                let consent = await approve(offer)
                approvalExpiry?.cancel()
                approvalExpiry = nil
                guard !closed, !Task.isCancelled else { return }
                if !consent {
                    await sendTerminal(.declined, on: link)
                    finish(.declined)
                    return
                }
                approved = true
            }
            guard approved, !closed else { return }
            if stored {
                await acknowledgeStored(on: link)
                return
            }

            let total = UInt64(offer.byteCount)
            let offset: UInt64
            do {
                #if os(iOS)
                try FileManager.default.createDirectory(
                    at: staging, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
                )
                #endif
                offset = try await files.prepare(digest: offer.sha256, byteCount: total,
                                                 reservesIndexSpace: offer.kind == .archive)
            } catch NearbyArchiveFiles.TransferError.insufficientStorage {
                await sendTerminal(.noSpace, on: link)
                finish(.failed(NearbyPrivateTransferError.insufficientStorage.localizedDescription))
                return
            }
            guard !closed, !Task.isCancelled else { return }
            try await link.write(NearbyPrivateWire.Code.resume.data + NearbyPrivateWire.data(offset))
            if !admitted {
                admitted = true
                leaseDeadline = .now + idleTimeout
            }
            var received = offset
            event(.progress(Int(received), offer.byteCount))
            while received < total {
                let length = Int(min(total - received, UInt64(NearbyArchiveFiles.chunkBytes)))
                let bytes = try await link.read(length)
                guard !closed else { throw CancellationError() }
                received = try await files.append(bytes, at: received, digest: offer.sha256, byteCount: total)
                leaseDeadline = .now + idleTimeout
                event(.progress(Int(received), offer.byteCount))
            }
            try await link.expect(.end)
            let file = try await files.verifiedFile(digest: offer.sha256, byteCount: total)
            guard !closed, !Task.isCancelled else { return }
            try await install(offer, file)
            guard !closed else { return }
            stored = true
            storedExpiry = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: NearbyPrivateWire.completionGrace) }
                catch { return }
                self?.finish(.completed)
            }
            await acknowledgeStored(on: link)
        } catch is CancellationError {
            return
        } catch let error as NearbyPrivateTransferError where error.retryable {
            // The exact approved offer and its synchronized prefix stay live for this sender only.
            return
        } catch {
            guard !closed else { return }
            await sendTerminal(.failed, on: link)
            finish(.failed(error.localizedDescription))
        }
    }

    private func readOffer(on link: NearbyPrivateLink) async -> NearbyPrivateOffer? {
        // Receipt of this byte proves the receiver finished validating the sender's TLS identity.
        // Invalid framing before a valid offer leaves the session available to the pinned sender.
        do {
            try await link.write(NearbyPrivateWire.Code.ready.data)
            let header = try await link.read(4)
            let length = Int(NearbyPrivateWire.integer(header, as: UInt32.self))
            guard (1...NearbyPrivateWire.maximumOfferBytes).contains(length) else { return nil }
            let packet = try await link.read(length)
            let offer = try JSONDecoder().decode(NearbyPrivateOffer.self, from: packet)
            return offer.kind.version == invitation.version ? offer : nil
        } catch {
            return nil
        }
    }

    private func sendTerminal(_ code: NearbyPrivateWire.Code, on link: NearbyPrivateLink) async {
        do {
            try await link.write(code.data)
            try await link.expect(.received, timeout: .seconds(3))
        } catch {}
    }

    private func acknowledgeStored(on link: NearbyPrivateLink) async {
        do {
            try await link.write(NearbyPrivateWire.Code.stored.data)
            try await link.expect(.received, timeout: .seconds(3))
            finish(.completed)
        } catch {}
    }

    private func finish(_ result: NearbyPrivateEvent?) {
        guard !closed else { return }
        closed = true
        pin.clear()
        listener.cancel()
        expiry?.cancel()
        approvalExpiry?.cancel()
        storedExpiry?.cancel()
        link?.close()
        let task = serving
        task?.cancel()
        let staging = self.staging
        Task {
            await task?.value
            try? FileManager.default.removeItem(at: staging)
        }
        if let result { event(result) }
    }

    /// Call once at app launch, before any private receiving sessions can start.
    static func removeAbandonedStages(in directory: URL) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let root = try? directory.resourceValues(forKeys: keys), root.isDirectory == true,
              root.isSymbolicLink == false,
              let folders = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                        includingPropertiesForKeys: Array(keys)) else { return }
        for folder in folders {
            let name = folder.lastPathComponent.utf8
            guard name.count == 32,
                  name.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  let info = try? folder.resourceValues(forKeys: keys),
                  info.isDirectory == true, info.isSymbolicLink == false else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private final class PeerPin: @unchecked Sendable {
        private let lock = NSLock()
        private var fingerprint: String?
        var value: String? { lock.withLock { fingerprint } }

        func setIfUnset(_ value: String) -> Bool {
            lock.withLock {
                if let fingerprint { return fingerprint == value }
                fingerprint = value
                return true
            }
        }

        func clear() { lock.withLock { fingerprint = nil } }
    }
}

/// Sends only the offer selected in the UI. Call send only after the owner approves the offer and recipient.
@MainActor
final class NearbyPrivateSenderSession {
    let invitation: NearbyPrivateInvitation
    let offer: NearbyPrivateOffer

    private let target: NearbyPrivateInvitation
    private let identity: NearbyPrivateTLS.Identity
    private let source: URL
    private let event: @MainActor (NearbyPrivateEvent) -> Void
    private let idleTimeout: Duration
    private var started = false
    private var cancelled = false
    private var expired = false
    private var admitted = false
    private var furthestSent: UInt64 = 0
    private var leaseDeadline: ContinuousClock.Instant
    private var lookup: NearbyPrivateEndpointLookup?
    private var link: NearbyPrivateLink?
    private var opening: Task<NearbyArchiveReader, Error>?
    private var expiry: Task<Void, Never>?

    init(receiver: NearbyPrivateInvitation, offer: NearbyPrivateOffer, source: URL, idleTimeout: Duration? = nil,
         event: @escaping @MainActor (NearbyPrivateEvent) -> Void) throws {
        let identity = try NearbyPrivateTLS.Identity()
        guard receiver.role == .receiver, receiver.version == offer.kind.version, source.isFileURL,
              let invitation = NearbyPrivateInvitation(role: .sender, service: receiver.service,
                                                       fingerprint: identity.fingerprint, version: receiver.version) else {
            throw NearbyPrivateTransferError.invalidInvitation
        }
        self.invitation = invitation
        self.identity = identity
        self.target = receiver
        self.offer = offer
        self.source = source
        self.event = event
        self.idleTimeout = idleTimeout ?? NearbyPrivateWire.idleLifetime
        self.leaseDeadline = .now + self.idleTimeout
        expiry = Task { @MainActor [weak self] in
            while let deadline = self?.leaseDeadline {
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                guard let self, !self.cancelled else { return }
                if self.leaseDeadline <= .now {
                    self.expired = true
                    self.interrupt()
                    return
                }
            }
        }
    }

    deinit { expiry?.cancel() }

    func cancel() {
        cancelled = true
        expiry?.cancel()
        interrupt()
    }

    func send() async throws {
        guard !started else { throw NearbyPrivateTransferError.alreadyStarted }
        try checkActive()
        started = true
        event(.waiting)
        defer { expiry?.cancel(); interrupt() }
        do {
            try await withTaskCancellationHandler {
                let original = try await openReader(at: 0)
                try await runAttempts(original: original)
                event(.completed)
            } onCancel: {
                Task { @MainActor [weak self] in self?.cancel() }
            }
        } catch {
            if expired {
                let error = NearbyPrivateTransferError.expired
                event(.failed(error.localizedDescription))
                throw error
            }
            if cancelled || Task.isCancelled { throw CancellationError() }
            if (error as? NearbyPrivateTransferError) == .declined {
                event(.declined)
            } else {
                event(.failed(error.localizedDescription))
            }
            throw error
        }
    }

    private func runAttempts(original: NearbyArchiveReader) async throws {
        var freshReader: NearbyArchiveReader? = original
        for attempt in 0..<7 {
            do {
                try checkActive()
                let endpoint = try await resolve()
                try checkActive()
                let parameters = NearbyPrivateTLS.clientParameters(identity: identity, expectedPeer: target.fingerprint)
                let link = NearbyPrivateLink(NWConnection(to: endpoint, using: parameters))
                self.link = link
                // The original verified descriptor can serve the first offset-zero attempt only.
                let reader = freshReader
                freshReader = nil
                defer { link.close(); self.link = nil }
                try await send(on: link, using: reader)
                return
            } catch let error as NearbyPrivateTransferError where error.retryable && attempt < 6 {
                try checkActive()
                try await Task.sleep(for: .milliseconds(min(500 * (1 << attempt), 3_000)))
            }
        }
    }

    private func resolve() async throws -> NWEndpoint {
        let lookup = NearbyPrivateEndpointLookup(service: target.service)
        self.lookup = lookup
        defer { self.lookup = nil }
        return try await lookup.find()
    }

    private func send(on link: NearbyPrivateLink, using freshReader: NearbyArchiveReader?) async throws {
        guard await link.connect() else { throw NearbyPrivateTransferError.peerUnavailable }
        try checkActive()
        try await link.expect(.ready)
        try await link.write(try NearbyPrivateWire.encoded(offer))
        let status = try await link.code(timeout: NearbyPrivateWire.approvalTime + .seconds(5))
        if status == .stored {
            try? await link.write(NearbyPrivateWire.Code.received.data)
            return
        }
        guard status == .resume else { try await reject(status, on: link) }
        let bytes = try await link.read(8)
        let offset = NearbyPrivateWire.integer(bytes, as: UInt64.self)
        let total = UInt64(offer.byteCount)
        guard offset <= total else { throw NearbyPrivateTransferError.invalidMessage }
        if !admitted {
            admitted = true
            leaseDeadline = .now + idleTimeout
        }
        if offset < total {
            let reader: NearbyArchiveReader
            if offset == 0, let freshReader { reader = freshReader }
            else { reader = try await openReader(at: offset) }
            var sent = offset
            event(.progress(Int(sent), offer.byteCount))
            while sent < total {
                try checkActive()
                guard let chunk = try await reader.nextChunk(), !chunk.isEmpty, UInt64(chunk.count) <= total - sent else {
                    throw NearbyPrivateTransferError.changedSource
                }
                try await link.write(chunk)
                sent += UInt64(chunk.count)
                if sent > furthestSent {
                    furthestSent = sent
                    leaseDeadline = .now + idleTimeout
                }
                event(.progress(Int(sent), offer.byteCount))
            }
        }
        try checkActive()
        try await link.write(NearbyPrivateWire.Code.end.data)
        let result = try await link.code(timeout: NearbyPrivateWire.installTime)
        guard result == .stored else { try await reject(result, on: link) }
        try? await link.write(NearbyPrivateWire.Code.received.data)
    }

    private func reject(_ code: NearbyPrivateWire.Code, on link: NearbyPrivateLink) async throws -> Never {
        let error: NearbyPrivateTransferError
        switch code {
        case .declined: error = .declined
        case .failed: error = .receiverFailed
        case .noSpace: error = .insufficientStorage
        default: throw NearbyPrivateTransferError.invalidMessage
        }
        try? await link.write(NearbyPrivateWire.Code.received.data)
        throw error
    }

    private func openReader(at offset: UInt64) async throws -> NearbyArchiveReader {
        let source = self.source
        let offer = self.offer
        let task = Task.detached(priority: .utility) {
            try NearbyArchiveReader(file: source, byteCount: UInt64(offer.byteCount), offset: offset, verifying: offer.sha256)
        }
        opening = task
        defer { opening = nil }
        do {
            let reader = try await task.value
            try checkActive()
            return reader
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as NearbyPrivateTransferError {
            throw error
        } catch {
            throw NearbyPrivateTransferError.changedSource
        }
    }

    private func checkActive() throws {
        if expired { throw NearbyPrivateTransferError.expired }
        if cancelled { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func interrupt() {
        lookup?.cancel()
        link?.close()
        opening?.cancel()
    }
}

/// Resolves only the one advertised name carried in the receiver's invitation.
@MainActor
private final class NearbyPrivateEndpointLookup {
    private let service: String
    private var browser: NWBrowser?
    private var result: CheckedContinuation<NWEndpoint, Error>?
    private var timeout: Task<Void, Never>?

    init(service: String) { self.service = service }

    func find() async throws -> NWEndpoint {
        try await withCheckedThrowingContinuation { continuation in
            result = continuation
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            parameters.prohibitedInterfaceTypes = [.cellular]
            let browser = NWBrowser(for: .bonjour(type: NearbyPrivateWire.serviceType, domain: NearbyPrivateWire.domain),
                                    using: parameters)
            self.browser = browser
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor in self?.match(results) }
            }
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor in self?.finish(.failure(NearbyPrivateTransferError.peerUnavailable)) }
                }
            }
            timeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(8)) }
                catch { return }
                self?.finish(.failure(NearbyPrivateTransferError.peerUnavailable))
            }
            browser.start(queue: .main)
        }
    }

    func cancel() { finish(.failure(CancellationError())) }

    private func match(_ results: Set<NWBrowser.Result>) {
        for item in results {
            guard case let .service(name, type, domain, _) = item.endpoint, name == service,
                  type == NearbyPrivateWire.serviceType || type == NearbyPrivateWire.serviceType + ".",
                  domain == NearbyPrivateWire.domain || domain == "local" else { continue }
            if let loopback = item.interfaces.first(where: { $0.type == .loopback }) {
                finish(.success(.service(name: name, type: type, domain: domain, interface: loopback)))
            } else {
                finish(.success(item.endpoint))
            }
            return
        }
    }

    private func finish(_ value: Result<NWEndpoint, Error>) {
        let result = self.result
        self.result = nil
        timeout?.cancel()
        timeout = nil
        browser?.cancel()
        browser = nil
        result?.resume(with: value)
    }
}

@MainActor
private final class NearbyPrivateLink {
    private let connection: NWConnection
    private var connecting: CheckedContinuation<Bool, Never>?
    private var idle: Task<Void, Never>?
    private var closed = false

    init(_ connection: NWConnection) { self.connection = connection }

    deinit {
        idle?.cancel()
        connection.cancel()
    }

    func connect() async -> Bool {
        guard !closed else { return false }
        defer { clearDeadline() }
        return await withCheckedContinuation { continuation in
            connecting = continuation
            connection.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready: self.connected(NearbyPrivateTLS.isPrivate(self.connection))
                    case .failed, .cancelled: self.close()
                    default: break
                    }
                }
            }
            deadline(.seconds(8))
            connection.start(queue: .main)
        }
    }

    func read(_ length: Int, timeout: Duration = .seconds(30)) async throws -> Data {
        try Task.checkCancellation()
        guard !closed else { throw NearbyPrivateTransferError.connectionLost }
        deadline(timeout)
        defer { clearDeadline() }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { bytes, _, _, error in
                if let bytes, bytes.count == length, error == nil {
                    continuation.resume(returning: bytes)
                } else {
                    continuation.resume(throwing: NearbyPrivateTransferError.connectionLost)
                }
            }
        }
    }

    func code(timeout: Duration = .seconds(30)) async throws -> NearbyPrivateWire.Code {
        let bytes = try await read(1, timeout: timeout)
        guard let byte = bytes.first, let code = NearbyPrivateWire.Code(rawValue: byte) else {
            throw NearbyPrivateTransferError.invalidMessage
        }
        return code
    }

    func expect(_ expected: NearbyPrivateWire.Code, timeout: Duration = .seconds(30)) async throws {
        guard try await code(timeout: timeout) == expected else { throw NearbyPrivateTransferError.invalidMessage }
    }

    func write(_ data: Data) async throws {
        try Task.checkCancellation()
        guard !closed else { throw NearbyPrivateTransferError.connectionLost }
        deadline(.seconds(30))
        defer { clearDeadline() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if error == nil { continuation.resume() }
                else { continuation.resume(throwing: NearbyPrivateTransferError.connectionLost) }
            })
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        clearDeadline()
        connected(false)
        connection.cancel()
    }

    private func connected(_ ready: Bool) {
        let continuation = connecting
        connecting = nil
        continuation?.resume(returning: ready)
    }

    private func deadline(_ duration: Duration) {
        clearDeadline()
        idle = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: duration) }
            catch { return }
            self?.close()
        }
    }

    private func clearDeadline() {
        idle?.cancel()
        idle = nil
    }
}
