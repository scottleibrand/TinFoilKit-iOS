import CryptoKit
import Foundation
import Network
import Security

struct NearbyPrivateInvitation: Equatable, Sendable {
    enum Role: String, Sendable {
        case receiver, sender
    }

    enum Version: String, Sendable {
        case archive = "v1"
        case savedText = "v2"
        case onlineAnswer = "v3"
    }

    private static let prefix = "tinfoilkit-offer://"

    let role: Role
    let service: String
    let fingerprint: String
    let version: Version

    var link: String {
        Self.prefix + version.rawValue + "/" + role.rawValue + "/" + service + "/" + fingerprint
    }

    init?(role: Role, service: String, fingerprint: String, version: Version = .archive) {
        guard Self.isLowercaseHex(service, length: 32), Self.isLowercaseHex(fingerprint, length: 64) else { return nil }
        self.role = role
        self.service = service
        self.fingerprint = fingerprint
        self.version = version
    }

    init?(link: String) {
        // Reject alternate URL spellings, including escaping, query parameters and trailing delimiters.
        guard link.utf8.count <= Self.prefix.utf8.count + 3 + 8 + 1 + 32 + 1 + 64,
              link.hasPrefix(Self.prefix) else { return nil }
        let parts = link.dropFirst(Self.prefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 4, let version = Version(rawValue: String(parts[0])),
              let role = Role(rawValue: String(parts[1])) else { return nil }
        self.init(role: role, service: String(parts[2]), fingerprint: String(parts[3]), version: version)
    }

    fileprivate static func isLowercaseHex(_ value: String, length: Int) -> Bool {
        value.utf8.count == length && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// Separate, mutually pinned TLS for privately approved offers.
enum NearbyPrivateTLS {
    struct Identity: @unchecked Sendable {
        let fingerprint: String
        fileprivate let protocolIdentity: sec_identity_t

        init() throws {
            let identity = try NearbyPublicTLS.Certificate.makeIdentity(
                commonName: "Tinfoil Kit Nearby Private", allowClientAuthentication: true
            )
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
                  let certificate, let protocolIdentity = sec_identity_create(identity) else {
                throw IdentityError.unavailable
            }
            self.protocolIdentity = protocolIdentity
            fingerprint = NearbyPrivateTLS.fingerprint(of: certificate)
        }
    }

    private enum IdentityError: LocalizedError {
        case unavailable

        var errorDescription: String? { "The phone couldn’t create a private sharing identity." }
    }

    private static let applicationProtocol = "tfk-offer/1"
    private static let trustQueue = DispatchQueue(label: "org.tinfoilkit.nearby-private-tls")

    static func listenerParameters(identity: Identity, expectedPeer: @escaping @Sendable () -> String?) -> NWParameters {
        let parameters = makeParameters(identity: identity, expectedPeer: expectedPeer)
        parameters.acceptLocalOnly = true
        return parameters
    }

    static func clientParameters(identity: Identity, expectedPeer: String) -> NWParameters {
        makeParameters(identity: identity, expectedPeer: { expectedPeer })
    }

    static func isPrivate(_ connection: NWConnection) -> Bool {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
              sec_protocol_metadata_get_negotiated_tls_protocol_version(metadata.securityProtocolMetadata) == .TLSv13 else {
            return false
        }
        if #available(iOS 18.5, macOS 15.5, *) {
            guard let negotiated = sec_protocol_metadata_copy_negotiated_protocol(metadata.securityProtocolMetadata) else {
                return false
            }
            defer { free(UnsafeMutableRawPointer(mutating: negotiated)) }
            return String(cString: negotiated) == applicationProtocol
        }
        guard let negotiated = sec_protocol_metadata_get_negotiated_protocol(metadata.securityProtocolMetadata) else {
            return false
        }
        return String(cString: negotiated) == applicationProtocol
    }

    private static func makeParameters(identity: Identity, expectedPeer: @escaping @Sendable () -> String?) -> NWParameters {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv13)
        sec_protocol_options_add_tls_application_protocol(security, applicationProtocol)
        sec_protocol_options_set_local_identity(security, identity.protocolIdentity)
        sec_protocol_options_set_peer_authentication_required(security, true)
        sec_protocol_options_set_tls_resumption_enabled(security, false)
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        sec_protocol_options_set_challenge_block(security, { _, complete in
            complete(identity.protocolIdentity)
        }, trustQueue)
        sec_protocol_options_set_verify_block(security, { _, peer, complete in
            guard let expected = expectedPeer(),
                  NearbyPrivateInvitation.isLowercaseHex(expected, length: 64),
                  let leaf = (SecTrustCopyCertificateChain(sec_trust_copy_ref(peer).takeRetainedValue()) as? [SecCertificate])?.first
            else {
                complete(false)
                return
            }
            let actual = fingerprint(of: leaf)
            var difference: UInt8 = 0
            for (left, right) in zip(actual.utf8, expected.utf8) { difference |= left ^ right }
            complete(difference == 0)
        }, trustQueue)

        let parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = true
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    private static func fingerprint(of certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02x", $0) }.joined()
    }
}
