import Foundation
import Network
import Security

@main
struct VerifyNearbyPrivateTLS {
    static func main() throws {
        let receiver = try NearbyPrivateTLS.Identity()
        let sender = try NearbyPrivateTLS.Identity()
        let other = try NearbyPrivateTLS.Identity()
        precondition(Set([receiver.fingerprint, sender.fingerprint, other.fingerprint]).count == 3)
        checkInvitations(receiver: receiver, sender: sender)

        let client = NearbyPrivateTLS.clientParameters(identity: sender, expectedPeer: receiver.fingerprint)
        try check(receiver: receiver, expectedSender: sender.fingerprint, client: client, succeeds: true)
        try check(receiver: receiver, expectedSender: nil, client: client, succeeds: false)
        try check(receiver: receiver, expectedSender: other.fingerprint, client: client, succeeds: false)
        let wrongServer = NearbyPrivateTLS.clientParameters(identity: sender, expectedPeer: other.fingerprint)
        try check(receiver: receiver, expectedSender: sender.fingerprint, client: wrongServer, succeeds: false)
        try check(receiver: receiver, expectedSender: sender.fingerprint, client: NearbyPublicTLS.clientParameters(),
                  succeeds: false)
        try check(receiver: receiver, expectedSender: sender.fingerprint, client: missingIdentity(), succeeds: false)
        print("Verified canonical private QR invitations and encrypted exchange only after both peers match their pins.")
    }

    private static func checkInvitations(receiver: NearbyPrivateTLS.Identity, sender: NearbyPrivateTLS.Identity) {
        let service = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let first = NearbyPrivateInvitation(role: .receiver, service: service, fingerprint: receiver.fingerprint)!
        let second = NearbyPrivateInvitation(role: .sender, service: service, fingerprint: sender.fingerprint)!
        precondition(NearbyPrivateInvitation(link: first.link) == first)
        precondition(NearbyPrivateInvitation(link: second.link) == second)
        let textPairing = NearbyPrivateInvitation(role: .receiver, service: service, fingerprint: receiver.fingerprint,
                                                   version: .savedText)!
        precondition(NearbyPrivateInvitation(link: textPairing.link) == textPairing)
        precondition(textPairing != first)
        let onlinePairing = NearbyPrivateInvitation(role: .receiver, service: service, fingerprint: receiver.fingerprint,
                                                     version: .onlineAnswer)!
        precondition(NearbyPrivateInvitation(link: onlinePairing.link) == onlinePairing)
        precondition(onlinePairing != textPairing)
        for invalid in [
            first.link.uppercased(), first.link + "/", first.link + "?x=1", first.link + "#fragment",
            first.link.replacingOccurrences(of: "/v1/", with: "/v4/"),
            first.link.replacingOccurrences(of: "receiver", with: "third-party"),
            first.link.replacingOccurrences(of: service, with: String(service.dropFirst())),
            first.link.replacingOccurrences(of: receiver.fingerprint, with: "g" + String(receiver.fingerprint.dropFirst())),
            first.link.replacingOccurrences(of: receiver.fingerprint, with: "%30" + String(receiver.fingerprint.dropFirst()))
        ] {
            precondition(NearbyPrivateInvitation(link: invalid) == nil)
        }
    }

    private final class Observation: @unchecked Sendable {
        var server: NWConnection?
        var serverRead = false
        var clientRead = false
    }

    private static func check(receiver: NearbyPrivateTLS.Identity, expectedSender: String?,
                              client parameters: NWParameters, succeeds: Bool) throws {
        let queue = DispatchQueue(label: "org.tinfoilkit.private-tls-fixture")
        let ready = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let observed = Observation()
        let parametersForListener = NearbyPrivateTLS.listenerParameters(identity: receiver, expectedPeer: { expectedSender })
        parametersForListener.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parametersForListener)
        defer {
            queue.sync { observed.server?.cancel() }
            listener.cancel()
        }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { server in
            observed.server = server
            server.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                guard NearbyPrivateTLS.isPrivate(server) else { server.cancel(); return }
                server.receive(minimumIncompleteLength: 1, maximumLength: 1) { bytes, _, _, _ in
                    guard bytes == Data([42]) else { return }
                    observed.serverRead = true
                    server.send(content: Data([99]), completion: .contentProcessed { _ in })
                }
            }
            server.start(queue: queue)
        }
        listener.start(queue: queue)
        precondition(ready.wait(timeout: .now() + 5) == .success, "Private TLS listener startup timed out")
        guard let port = listener.port else { fatalError("Private TLS listener could not open loopback") }

        let client = NWConnection(host: "127.0.0.1", port: port, using: parameters)
        defer { client.cancel() }
        client.stateUpdateHandler = { state in
            switch state {
            case .ready:
                guard NearbyPrivateTLS.isPrivate(client) else { finished.signal(); return }
                client.send(content: Data([42]), completion: .contentProcessed { error in
                    if error != nil { finished.signal() }
                })
                client.receive(minimumIncompleteLength: 1, maximumLength: 1) { data, _, _, _ in
                    observed.clientRead = data == Data([99])
                    finished.signal()
                }
            case .failed, .waiting, .cancelled:
                finished.signal()
            default:
                break
            }
        }
        client.start(queue: queue)
        _ = finished.wait(timeout: .now() + 4)
        let result = queue.sync { (observed.serverRead, observed.clientRead) }
        precondition(result == (succeeds, succeeds), "Unexpected private TLS application access: \(result)")
    }

    private static func missingIdentity() -> NWParameters {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_add_tls_application_protocol(security, "tfk-offer/1")
        let queue = DispatchQueue(label: "org.tinfoilkit.private-tls-fixture.no-client-identity")
        sec_protocol_options_set_verify_block(security, { _, _, complete in complete(true) }, queue)
        return NWParameters(tls: options, tcp: NWProtocolTCP.Options())
    }
}
