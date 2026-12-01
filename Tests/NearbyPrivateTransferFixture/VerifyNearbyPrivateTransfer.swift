import CryptoKit
import Foundation
import Network

@main
@MainActor
struct VerifyNearbyPrivateTransfer {
    enum Failure: Error { case timeout(String), link }
    static let chunk = NearbyArchiveFiles.chunkBytes

    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let stages = directory.appendingPathComponent("stages", isDirectory: true)
        let orphan = stages.appendingPathComponent(String(repeating: "a", count: 32), isDirectory: true)
        let unrelated = stages.appendingPathComponent("unrelated", isDirectory: true)
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        NearbyPrivateReceiverSession.removeAbandonedStages(in: stages)
        precondition(!FileManager.default.fileExists(atPath: orphan.path))
        precondition(FileManager.default.fileExists(atPath: unrelated.path))
        let source = directory.appendingPathComponent("source.zim")
        let bytes = Data((0..<(chunk * 3 + 27)).map { UInt8(truncatingIfNeeded: $0 / 313 ^ $0) })
        try bytes.write(to: source)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let offer = NearbyPrivateOffer(title: "Private fixture archive", byteCount: bytes.count, sha256: hash)!
        for title in ["abc\u{202E}xyz", "abc\u{2028}xyz", "abc\u{2029}xyz", String(repeating: "é", count: 81)] {
            precondition(NearbyPrivateOffer(title: title, byteCount: bytes.count, sha256: hash) == nil)
        }
        try await actualPair(source: source, offer: offer, contents: bytes, in: stages)
        try await sharedTextPairs(in: directory, stages: stages)
        try await approvalExpires(source: source, offer: offer, in: stages)
        try await rawResume(offer: offer, contents: bytes, in: stages)
        try await senderRetries(source: source, offer: offer, contents: bytes)
        try await wrongDigest(offer: offer, contents: bytes, in: stages)
        try await progressRenewsLease(offer: offer, contents: bytes, in: stages)
        print("Verified paired approval, rejected peers and malformed framing, exact resumed offsets, sender retry, expiry and progress renewal, digest rejection, and private-stage cleanup.")
    }

    static func sharedTextPairs(in directory: URL, stages: URL) async throws {
        let result = NearbySharedText(kind: .ask, title: "Shared Ask result", answer: "Use the cistern [3].",
                                      citations: [.init(number: 3, title: "Field handbook", origin: "Library")])!
        let page = NearbySharedText(kind: .web, title: "Emergency water", webText: "The guide explains cisterns.",
                                    webURL: URL(string: "https://www.epa.gov/ground-water-and-drinking-water"))!
        let publisher = URL(string: "https://www.epa.gov/ground-water-and-drinking-water")!
        let providerCopies = [NearbySharedText.Provider.gpt, .claude].map { provider in
            NearbySharedText(kind: .onlineAnswer, title: "Shared \(provider.title) answer",
                             answer: "The handbook discusses cisterns [2].",
                             citations: [.init(number: 2, title: "Drinking water", origin: "EPA",
                                               excerpt: "Optional saved excerpt about cisterns.", url: publisher)],
                             provider: provider)!
        }
        let originals = [result, page] + providerCopies
        let store = NearbySharedTextStore(directory: directory.appendingPathComponent("received"))
        let archiveInvite = NearbyPrivateInvitation(role: .receiver, service: String(repeating: "a", count: 32),
                                                    fingerprint: String(repeating: "b", count: 64))!
        let savedTextInvite = NearbyPrivateInvitation(role: .receiver, service: archiveInvite.service,
                                                       fingerprint: archiveInvite.fingerprint, version: .savedText)!
        for text in originals {
            let payload = try text.encoded()
            let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
            let kind = NearbyPrivateOffer.Kind(rawValue: text.kind.rawValue)!
            let offer = NearbyPrivateOffer(title: text.title, byteCount: payload.count, sha256: hash, kind: kind)!
            let source = directory.appendingPathComponent("selected.json")
            try payload.write(to: source)
            precondition(NearbyPrivateOffer(title: text.title, byteCount: NearbyPrivateOffer.maximumTextBytes + 1,
                                             sha256: hash, kind: kind) == nil)
            do {
                _ = try NearbyPrivateSenderSession(receiver: archiveInvite, offer: offer, source: source, event: { _ in })
                preconditionFailure("Saved text accepted an archive-only QR code")
            } catch NearbyPrivateTransferError.invalidInvitation {}
            if kind == .onlineAnswer {
                do {
                    _ = try NearbyPrivateSenderSession(receiver: savedTextInvite, offer: offer, source: source,
                                                       event: { _ in })
                    preconditionFailure("Online answer accepted an older saved-text QR code")
                } catch NearbyPrivateTransferError.invalidInvitation {}
            }
            try await actualPair(source: source, offer: offer, contents: payload, in: stages, store: store)
        }
        let matches = try await store.search("cistern")
        precondition(matches.count == originals.count && originals.allSatisfy { text in
            matches.contains { $0.content == text }
        })
        print("Verified local results, web text, and both provider answers with matching invitations and offline search.")
    }

    static func actualPair(source: URL, offer: NearbyPrivateOffer, contents: Data, in stages: URL,
                           store: NearbySharedTextStore? = nil) async throws {
        for accepted in [false, true] {
            let decision = Decision()
            var receiverEvents: [NearbyPrivateEvent] = []
            var senderEvents: [NearbyPrivateEvent] = []
            var installed = false
            let receiver = try NearbyPrivateReceiverSession(directory: stages, version: offer.kind.version, approve: { offered in
                precondition(offered == offer)
                return await decision.ask()
            }, install: { confirmed, path in
                let verified = try Data(contentsOf: path)
                precondition(confirmed == offer && verified == contents)
                if let store {
                    try await store.install(from: path, digest: confirmed.sha256,
                                            kind: NearbySharedText.Kind(rawValue: confirmed.kind.rawValue)!,
                                            expectedTitle: confirmed.title)
                }
                installed = true
            }, event: { receiverEvents.append($0) })
            defer { receiver.cancel() }
            let sender = try NearbyPrivateSenderSession(receiver: receiver.invitation, offer: offer, source: source,
                                                        event: { senderEvents.append($0) })
            try receiver.pinSender(sender.invitation)
            let send = Task { try await sender.send() }
            defer { sender.cancel(); send.cancel() }
            try await wait("recipient prompt") { decision.pending != nil }
            let stage = stages.appendingPathComponent(receiver.invitation.service)
            precondition(!FileManager.default.fileExists(atPath: stage.path))
            precondition(!installed && senderEvents == [.waiting])
            decision.resolve(accepted)
            if accepted {
                try await send.value
                try await wait("confirmed installation") { receiverEvents.contains(.completed) }
                precondition(installed && senderEvents.last == .completed)
            } else {
                do {
                    try await send.value
                    preconditionFailure("Declined archive was sent")
                } catch NearbyPrivateTransferError.declined {}
                try await wait("receiver decline") { receiverEvents.contains(.declined) }
                precondition(!installed && senderEvents.last == .declined)
            }
            try await wait("private stage gone") { !FileManager.default.fileExists(atPath: stage.path) }
        }
    }

    static func approvalExpires(source: URL, offer: NearbyPrivateOffer, in stages: URL) async throws {
        var prompted = false
        var cancelled = false
        var terminal: NearbyPrivateEvent?
        let receiver = try NearbyPrivateReceiverSession(directory: stages, approvalTimeout: .milliseconds(400),
                                                        approve: { _ in
            prompted = true
            do { try await Task.sleep(for: .seconds(20)) }
            catch { cancelled = Task.isCancelled }
            return true
        }, install: { _, _ in
            preconditionFailure("Expired consent allowed a transfer")
        }, event: { terminal = $0 })
        defer { receiver.cancel() }
        let sender = try NearbyPrivateSenderSession(receiver: receiver.invitation, offer: offer, source: source,
                                                    event: { _ in })
        try receiver.pinSender(sender.invitation)
        let send = Task { try await sender.send() }
        defer { sender.cancel(); send.cancel() }
        try await wait("expired approval stops the approval task") { prompted && cancelled }
        guard case .failed = terminal else { preconditionFailure("Expiry remained active") }
    }

    static func rawResume(offer: NearbyPrivateOffer, contents: Data, in stages: URL) async throws {
        var prompted = 0
        var progress = 0
        var completed = false
        var installed = false
        let receiver = try NearbyPrivateReceiverSession(directory: stages, approve: { approved in
            precondition(approved == offer)
            prompted += 1
            return true
        }, install: { confirmed, path in
            let verified = try Data(contentsOf: path)
            precondition(confirmed == offer && verified == contents)
            installed = true
        }, event: { event in
            if case let .progress(resumed, _) = event { progress = resumed }
            if event == .completed { completed = true }
        })
        defer { receiver.cancel() }
        let identity = try NearbyPrivateTLS.Identity()
        let invitation = NearbyPrivateInvitation(role: .sender, service: receiver.invitation.service,
                                                 fingerprint: identity.fingerprint)!
        try receiver.pinSender(invitation)
        let endpoint = try await RawPeer.find(receiver.invitation.service)
        let wrongIdentity = try NearbyPrivateTLS.Identity()
        let wrong = RawPeer(endpoint, identity: wrongIdentity, fingerprint: receiver.invitation.fingerprint)
        if await wrong.connect() {
            let leaked = await wrong.read(1)
            precondition(leaked == nil, "An unpinned sender obtained application data")
        }
        wrong.close()
        precondition(prompted == 0)

        let malformed = try await RawPeer.open(endpoint, identity: identity, matching: receiver.invitation)
        try await malformed.write(Data([0, 0, 8, 0]))
        let closed = await malformed.read(1)
        precondition(closed == nil && prompted == 0)
        malformed.close()

        let first = try await RawPeer.open(endpoint, identity: identity, matching: receiver.invitation)
        let zero = try await first.offer(offer)
        precondition(zero == 0)
        try await first.write(contents.subdata(in: 0..<chunk))
        try await first.write(contents.subdata(in: chunk..<(2 * chunk)))
        try await wait("synchronized private prefix") { progress == 2 * chunk }
        first.close()

        let altered = NearbyPrivateOffer(id: offer.id, title: "Different title",
                                         byteCount: offer.byteCount, sha256: offer.sha256)!
        let wrongOffer = try await RawPeer.open(endpoint, identity: identity, matching: receiver.invitation)
        try await wrongOffer.write(try RawPeer.message(altered))
        let alteredResponse = await wrongOffer.read(1)
        precondition(alteredResponse == nil && prompted == 1 && !installed)
        wrongOffer.close()

        let resumed = try await RawPeer.open(endpoint, identity: identity, matching: receiver.invitation)
        defer { resumed.close() }
        let offset = try await resumed.offer(offer)
        precondition(offset == 2 * chunk)
        try await resumed.write(contents.subdata(in: offset..<(offset + chunk)))
        try await resumed.write(contents.subdata(in: (offset + chunk)..<contents.count))
        try await resumed.write(Data([6]))
        let receipt = await resumed.read(1)
        precondition(receipt == Data([4]) && installed)
        try await resumed.write(Data([7]))
        try await wait("resume complete") { completed }
        let stage = stages.appendingPathComponent(receiver.invitation.service)
        try await wait("resumed private stage removed") { !FileManager.default.fileExists(atPath: stage.path) }
        precondition(prompted == 1)
    }

    static func senderRetries(source: URL, offer: NearbyPrivateOffer, contents: Data) async throws {
        let service = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let identity = try NearbyPrivateTLS.Identity()
        let invitation = NearbyPrivateInvitation(role: .receiver, service: service, fingerprint: identity.fingerprint)!
        let sender = try NearbyPrivateSenderSession(receiver: invitation, offer: offer, source: source, event: { _ in })
        let senderPin = sender.invitation.fingerprint
        let listener = try NWListener(using: NearbyPrivateTLS.listenerParameters(identity: identity,
                                                                                 expectedPeer: { senderPin }))
        defer { sender.cancel(); listener.cancel() }
        listener.service = .init(name: service, type: "_tfk-offer._tcp", domain: "local.")
        let probe = RetryProbe(offer: offer, contents: contents)
        listener.newConnectionHandler = { connection in
            Task { @MainActor in await probe.receive(connection) }
        }
        listener.start(queue: .main)
        try await sender.send()
        try await wait("sender acknowledgement after retry") { probe.confirmed }
        precondition(probe.acceptedOffers == [offer, offer] && probe.downloaded == contents)
    }

    static func wrongDigest(offer: NearbyPrivateOffer, contents: Data, in stages: URL) async throws {
        var terminal: NearbyPrivateEvent?
        let receiver = try NearbyPrivateReceiverSession(directory: stages, approve: { _ in true },
                                                        install: { _, _ in
            preconditionFailure("Install accepted bytes that did not match the approved SHA-256")
        }, event: { terminal = $0 })
        defer { receiver.cancel() }
        let identity = try NearbyPrivateTLS.Identity()
        try receiver.pinSender(NearbyPrivateInvitation(role: .sender, service: receiver.invitation.service,
                                                        fingerprint: identity.fingerprint)!)
        let endpoint = try await RawPeer.find(receiver.invitation.service)
        let peer = try await RawPeer.open(endpoint, identity: identity, matching: receiver.invitation)
        defer { peer.close() }
        let offset = try await peer.offer(offer)
        precondition(offset == 0)
        var damaged = contents
        damaged[damaged.count - 1] ^= 1
        try await peer.write(damaged)
        try await peer.write(Data([6]))
        let receipt = await peer.read(1)
        precondition(receipt == Data([5]))
        try await peer.write(Data([7]))
        try await wait("digest mismatch was reported") {
            if case .failed = terminal { return true }
            return false
        }
        let stage = stages.appendingPathComponent(receiver.invitation.service)
        try await wait("damaged private stage removed") { !FileManager.default.fileExists(atPath: stage.path) }
    }

    static func progressRenewsLease(offer: NearbyPrivateOffer, contents: Data, in stages: URL) async throws {
        let interval: Duration = .seconds(2)
        var completed = false
        let receiver = try NearbyPrivateReceiverSession(directory: stages, idleTimeout: interval, approve: { _ in true },
                                                        install: { _, path in
            let verified = try Data(contentsOf: path)
            precondition(verified == contents)
        }, event: { event in
            if event == .completed { completed = true }
        })
        defer { receiver.cancel() }
        let identity = try NearbyPrivateTLS.Identity()
        try receiver.pinSender(NearbyPrivateInvitation(role: .sender, service: receiver.invitation.service,
                                                        fingerprint: identity.fingerprint)!)
        let endpoint = try await RawPeer.find(receiver.invitation.service)
        let peer = try await RawPeer.open(endpoint, identity: identity, matching: receiver.invitation)
        defer { peer.close() }
        let offset = try await peer.offer(offer)
        precondition(offset == 0)
        let admitted = ContinuousClock.now
        for start in stride(from: 0, to: contents.count, by: chunk) {
            try await peer.write(contents.subdata(in: start..<min(start + chunk, contents.count)))
            try await Task.sleep(for: .milliseconds(650))
        }
        precondition(ContinuousClock.now - admitted > interval)
        try await peer.write(Data([6]))
        let receipt = await peer.read(1)
        precondition(receipt == Data([4]))
        try await peer.write(Data([7]))
        try await wait("completion after initial lease deadline") { completed }
    }

    @MainActor final class RetryProbe {
        private let offer: NearbyPrivateOffer
        private let contents: Data
        var acceptedOffers: [NearbyPrivateOffer] = []
        var downloaded = Data()
        var confirmed = false

        init(offer: NearbyPrivateOffer, contents: Data) {
            self.offer = offer
            self.contents = contents
        }

        func receive(_ connection: NWConnection) async {
            let peer = RawPeer(connection)
            defer { peer.close() }
            do {
                guard await peer.connect() else { return }
                try await peer.write(Data([1]))
                guard let header = await peer.read(4) else { throw Failure.link }
                let length = header.reduce(0) { ($0 << 8) | Int($1) }
                guard (1...1024).contains(length), let packet = await peer.read(length) else { throw Failure.link }
                let remote = try JSONDecoder().decode(NearbyPrivateOffer.self, from: packet)
                precondition(remote == offer)
                acceptedOffers.append(remote)
                let offset = downloaded.count
                var wireOffset = UInt64(offset).bigEndian
                try await peer.write(Data([2]) + withUnsafeBytes(of: &wireOffset) { Data($0) })
                if offset == 0 {
                    guard let prefix = await peer.read(chunk) else { throw Failure.link }
                    precondition(prefix == contents.prefix(chunk))
                    downloaded.append(prefix)
                    return
                }
                precondition(offset == chunk)
                while downloaded.count < contents.count {
                    let length = min(chunk, contents.count - downloaded.count)
                    guard let suffix = await peer.read(length) else { throw Failure.link }
                    downloaded.append(suffix)
                }
                guard downloaded == contents, await peer.read(1) == Data([6]) else { throw Failure.link }
                try await peer.write(Data([4]))
                confirmed = await peer.read(1) == Data([7])
            } catch {
                preconditionFailure("Unexpected fixture-side connection error: \(error)")
            }
        }
    }

    @MainActor final class Decision {
        var pending: CheckedContinuation<Bool, Never>?

        func ask() async -> Bool {
            await withCheckedContinuation { pending = $0 }
        }

        func resolve(_ value: Bool) {
            let continuation = pending
            pending = nil
            continuation?.resume(returning: value)
        }
    }

    static func wait(_ label: String, seconds: Int = 20, until ready: () -> Bool) async throws {
        let expiry = ContinuousClock.now + .seconds(seconds)
        while !ready() {
            guard ContinuousClock.now < expiry else { throw Failure.timeout(label) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Independent wire peer for negative tests and deterministic disconnection.
    @MainActor final class RawPeer {
        let connection: NWConnection
        private var connected: Bool?

        init(_ connection: NWConnection) { self.connection = connection }

        convenience init(_ endpoint: NWEndpoint, identity: NearbyPrivateTLS.Identity, fingerprint: String) {
            self.init(NWConnection(to: endpoint, using: NearbyPrivateTLS.clientParameters(
                identity: identity, expectedPeer: fingerprint
            )))
        }

        func close() { connection.cancel() }

        func connect() async -> Bool {
            connection.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready: self.connected = NearbyPrivateTLS.isPrivate(self.connection)
                    case .failed, .cancelled: self.connected = false
                    default: break
                    }
                }
            }
            connection.start(queue: .main)
            try? await wait("raw handshake", seconds: 5) { connected != nil }
            return connected == true
        }

        func read(_ count: Int) async -> Data? {
            let deadline = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
                self.close()
            }
            defer { deadline.cancel() }
            return await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { bytes, _, _, _ in
                    continuation.resume(returning: bytes?.count == count ? bytes : nil)
                }
            }
        }

        func write(_ bytes: Data) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: bytes, completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                })
            }
        }

        static func message(_ offer: NearbyPrivateOffer) throws -> Data {
            let bytes = try JSONEncoder().encode(offer)
            var count = UInt32(bytes.count).bigEndian
            return withUnsafeBytes(of: &count) { Data($0) } + bytes
        }

        func offer(_ offer: NearbyPrivateOffer) async throws -> Int {
            try await write(Self.message(offer))
            guard await read(1) == Data([2]), let bytes = await read(8) else { throw Failure.link }
            return bytes.reduce(0) { ($0 << 8) | Int($1) }
        }

        static func open(_ endpoint: NWEndpoint, identity: NearbyPrivateTLS.Identity,
                         matching invitation: NearbyPrivateInvitation) async throws -> RawPeer {
            for _ in 0..<5 {
                let peer = RawPeer(endpoint, identity: identity, fingerprint: invitation.fingerprint)
                if await peer.connect(), await peer.read(1) == Data([1]) { return peer }
                peer.close()
                try await Task.sleep(for: .milliseconds(100))
            }
            throw Failure.link
        }

        static func find(_ service: String) async throws -> NWEndpoint {
            let monitor = Monitor()
            let browser = NWBrowser(for: .bonjour(type: "_tfk-offer._tcp", domain: "local."), using: .tcp)
            defer { browser.cancel() }
            browser.browseResultsChangedHandler = { change, _ in
                Task { @MainActor in
                    for result in change {
                        guard case let .service(name, type, domain, _) = result.endpoint, name == service else { continue }
                        if let loopback = result.interfaces.first(where: { $0.type == .loopback }) {
                            monitor.endpoint = .service(name: name, type: type, domain: domain, interface: loopback)
                        } else {
                            monitor.endpoint = result.endpoint
                        }
                    }
                }
            }
            browser.start(queue: .main)
            try await wait("private offer discovery") { monitor.endpoint != nil }
            return monitor.endpoint!
        }

        @MainActor final class Monitor {
            var endpoint: NWEndpoint?
        }
    }
}
