import CryptoKit
import Foundation

@main
@MainActor
struct VerifyNearbyPublicWeb {
    enum Failure: Error { case timedOut(String), missingPin, wrongBytes(String), unexpectedTransfer(String) }

    private static let expectedDigests = [
        "cdc-emergency-water-v1": "fa71ef7d695c28633539d5a0b10339b696992ae4d3e69aaf4f8374c32fb54d60",
        "fda-power-outage-food-v1": "f4919ef3b5cfe1852b1e0a421a217e689eac0a7d51f0089136c8ce7557581786"
    ]

    static func main() async throws {
        let working = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let resources = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let entries = NearbyPublicWebEdition.editions.map(\.entry)
        let identifiers = Set(entries.map(\.id))
        guard identifiers == Set(expectedDigests.keys) else { throw Failure.missingPin }

        var expected = [String: Data]()
        for entry in entries {
            let bundled = resources.appendingPathComponent(entry.id).appendingPathExtension("txt")
            let data = try Data(contentsOf: bundled)
            guard digest(data) == expectedDigests[entry.id],
                  entry.manifest.sha256 == expectedDigests[entry.id],
                  entry.manifest.byteCount == data.count else { throw Failure.wrongBytes(entry.id) }
            expected[entry.id] = data
        }

        let firstFolder = working.appendingPathComponent("first")
        let freshFolder = working.appendingPathComponent("fresh")
        let seedReferences = references(entries, in: working.appendingPathComponent("seed"), bundled: resources)
        let firstReferences = references(entries, in: firstFolder)
        let freshReferences = references(entries, in: freshFolder)
        let seed = NearbyDiscovery(publicReferences: seedReferences)
        let first = NearbyDiscovery(publicReferences: firstReferences)
        let fresh = NearbyDiscovery(publicReferences: freshReferences)
        defer { seed.stop(); first.stop(); fresh.stop() }

        try verifyCopies(seedReferences, expected: expected)
        seed.start(publicSync: false)
        first.start(publicSync: true)
        try await confirmNoTransfer(to: first, from: seed, references: firstReferences,
                                    reason: "public references were served with sharing off")
        first.stop()
        seed.stop()

        seed.start(publicSync: true)
        first.start(publicSync: false)
        try await confirmNoTransfer(to: first, from: seed, references: firstReferences,
                                    reason: "public references were received with sharing off")
        first.stop()

        // Both parties opt in. Discovering the peer is enough to request both distinct catalog entries.
        first.start(publicSync: true)
        try await wait("automatic CDC and FDA receipt") {
            Set(first.publicReferences.map(\.id)) == identifiers && first.activePublicReceiveIDs.isEmpty
        }
        try verifyCopies(firstReferences, expected: expected, storedIn: firstFolder)
        seed.stop()
        first.stop()

        // A new discovery coordinator sees only the persisted received files. The original seed is offline.
        let relayReferences = references(entries, in: firstFolder)
        let relay = NearbyDiscovery(publicReferences: relayReferences)
        defer { relay.stop() }
        relay.start(publicSync: true)
        fresh.start(publicSync: true)
        try await wait("new receiver discovered the relay") {
            relay.localID.map { id in fresh.peers.contains { $0.id == id } } == true
        }
        try await wait("relay of both persisted public references") {
            Set(fresh.publicReferences.map(\.id)) == identifiers && fresh.activePublicReceiveIDs.isEmpty
        }
        try verifyCopies(freshReferences, expected: expected, storedIn: freshFolder)
        fresh.stop()
        try await verifyHideAndRestore(entries: entries, expected: expected, relay: relay,
                                       relayReferences: relayReferences, relayFolder: firstFolder, seed: seed, in: working)
        print("Verified automatic Nearby v3 transfer and disk-backed relay of exact CDC/FDA editions, sharing off in both directions, and hide/restore.")
    }

    private static func verifyHideAndRestore(entries: [NearbyPublicReference.Entry], expected: [String: Data],
                                             relay: NearbyDiscovery, relayReferences: [NearbyPublicReference],
                                             relayFolder: URL, seed: NearbyDiscovery, in working: URL) async throws {
        guard let hidden = relayReferences.first(where: { $0.entry.id == "cdc-emergency-water-v1" }) else {
            throw Failure.missingPin
        }
        try hidden.hideReceived()
        relay.refreshPublicReference(hidden.entry.id)
        guard hidden.isHidden, hidden.verifiedCopy() == nil, hidden.admission() == .unlisted,
              !FileManager.default.fileExists(atPath: relayFolder.appendingPathComponent(hidden.entry.id + ".txt").path),
              !relay.receivedPublicItem(hidden.entry.id) else {
            throw Failure.unexpectedTransfer("hiding a received copy left it available for relay")
        }
        let probeReferences = references(entries, in: working.appendingPathComponent("hidden-probe"))
        let probe = NearbyDiscovery(publicReferences: probeReferences)
        defer { probe.stop() }
        probe.start(publicSync: true)
        try await wait("unhidden FDA edition still relays") {
            probe.receivedPublicItem("fda-power-outage-food-v1") && probe.activePublicReceiveIDs.isEmpty
        }
        guard !probe.receivedPublicItem(hidden.entry.id),
              probeReferences.first(where: { $0.entry.id == hidden.entry.id })?.verifiedCopy() == nil else {
            throw Failure.unexpectedTransfer("a hidden reference reached a fresh receiver")
        }
        probe.stop()
        try hidden.allowReceiveAgain()
        relay.refreshPublicReference(hidden.entry.id)
        guard !hidden.isHidden, hidden.admission() == .receive, hidden.verifiedCopy() == nil else {
            throw Failure.unexpectedTransfer("restored edition did not reopen admission")
        }
        seed.start(publicSync: true)
        try await wait("restored CDC edition received again") { relay.receivedPublicItem(hidden.entry.id) }
        try verifyCopies(relayReferences, expected: expected, storedIn: relayFolder)
    }

    private static func references(_ entries: [NearbyPublicReference.Entry], in directory: URL,
                                   bundled: URL? = nil) -> [NearbyPublicReference] {
        entries.map { entry in
            NearbyPublicReference(
                entry: entry, directory: directory,
                bundledFile: bundled?.appendingPathComponent(entry.id).appendingPathExtension("txt"),
                allowsHiding: true, availableCapacity: { _ in Int64.max }
            )
        }
    }

    private static func verifyCopies(_ references: [NearbyPublicReference], expected: [String: Data],
                                     storedIn directory: URL? = nil) throws {
        for reference in references {
            let id = reference.entry.id
            guard let bytes = expected[id], let saved = reference.verifiedCopy(), saved.data == bytes,
                  saved.origin == (directory == nil ? .bundled : .received),
                  digest(saved.data) == expectedDigests[id], reference.checkpoint().isEmpty else {
                throw Failure.wrongBytes(id)
            }
            if let directory {
                let file = directory.appendingPathComponent(id).appendingPathExtension("txt")
                guard try Data(contentsOf: file) == bytes else { throw Failure.wrongBytes(id) }
            }
        }
    }

    private static func confirmNoTransfer(to receiver: NearbyDiscovery, from sender: NearbyDiscovery,
                                          references: [NearbyPublicReference], reason: String) async throws {
        try await wait("peers discovered with sharing disabled") {
            guard let senderID = sender.localID, let receiverID = receiver.localID else { return false }
            return receiver.peers.contains { $0.id == senderID } && sender.peers.contains { $0.id == receiverID }
        }
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            try Task.checkCancellation()
            guard receiver.publicReferences.isEmpty, receiver.activePublicReceiveIDs.isEmpty,
                  references.allSatisfy({ $0.verifiedCopy() == nil && $0.checkpoint().isEmpty }) else {
                throw Failure.unexpectedTransfer(reason)
            }
            try await Task.sleep(for: .milliseconds(40))
        } while ContinuousClock.now < deadline
    }

    private static func wait(_ label: String, timeout: Duration = .seconds(25),
                             until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !ready() {
            guard ContinuousClock.now < deadline else { throw Failure.timedOut(label) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
