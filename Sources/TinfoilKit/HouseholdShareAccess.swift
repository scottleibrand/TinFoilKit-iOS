import Foundation
import Security

struct HouseholdShareAccess {
    struct Guest: Identifiable, Sendable {
        let id: UUID
        let name: String
        let invitationPath: String?
    }

    static let maximumGuests = 16
    private static let maximumNameBytes = 80
    private static let invitationPrefix = "/join/"

    private enum Secret {
        case invitation(String)
        case credential(String)

        var value: String {
            switch self {
            case let .invitation(value), let .credential(value): value
            }
        }
    }

    private struct Entry {
        let id: UUID
        let name: String
        var secret: Secret
    }

    private var entries: [Entry] = []

    var guests: [Guest] {
        entries.map { entry in
            let path: String?
            if case let .invitation(token) = entry.secret {
                path = Self.invitationPrefix + token
            } else {
                path = nil
            }
            return Guest(id: entry.id, name: entry.name, invitationPath: path)
        }
    }

    mutating func invite(name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.utf8.count <= Self.maximumNameBytes,
              trimmed.unicodeScalars.allSatisfy({
                  switch $0.properties.generalCategory {
                  case .control, .lineSeparator, .paragraphSeparator: false
                  default: true
                  }
              }) else { throw AccessError.invalidName }
        guard entries.count < Self.maximumGuests else { throw AccessError.guestLimit }
        let token = try newToken()
        entries.append(Entry(id: UUID(), name: trimmed, secret: .invitation(token)))
    }

    func hasInvitation(_ path: String) -> Bool {
        invitationIndex(for: path) != nil
    }

    mutating func redeem(_ path: String) throws -> String? {
        guard let index = invitationIndex(for: path) else { return nil }
        let credential = try newToken()
        entries[index].secret = .credential(credential)
        return credential
    }

    func guestID(for credential: String) -> UUID? {
        guard Self.isToken(credential.utf8) else { return nil }
        var match: UUID?
        for entry in entries {
            if case let .credential(token) = entry.secret, Self.matches(credential.utf8, token.utf8) {
                match = entry.id
            }
        }
        return match
    }

    mutating func revoke(_ id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        return true
    }

    mutating func removeAll() {
        entries.removeAll()
    }

    private func invitationIndex(for path: String) -> Int? {
        let bytes = path.utf8
        let prefix = Self.invitationPrefix.utf8
        guard bytes.starts(with: prefix) else { return nil }
        let candidate = bytes.dropFirst(prefix.count)
        guard Self.isToken(candidate) else { return nil }
        var match: Int?
        for (index, entry) in entries.enumerated() {
            if case let .invitation(token) = entry.secret, Self.matches(candidate, token.utf8) {
                match = index
            }
        }
        return match
    }

    private func newToken() throws -> String {
        for _ in 0..<4 {
            var entropy = [UInt8](repeating: 0, count: 32)
            let status = entropy.withUnsafeMutableBytes { buffer in
                SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
            }
            guard status == errSecSuccess else { throw AccessError.randomUnavailable }
            let value = entropy.map { String(format: "%02x", $0) }.joined()
            if !entries.contains(where: { Self.matches(value.utf8, $0.secret.value.utf8) }) {
                return value
            }
        }
        throw AccessError.randomUnavailable
    }

    private static func isToken(_ bytes: some Collection<UInt8>) -> Bool {
        bytes.count == 64 && bytes.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func matches(_ candidate: some Collection<UInt8>, _ stored: String.UTF8View) -> Bool {
        var difference: UInt8 = 0
        for (left, right) in zip(candidate, stored) { difference |= left ^ right }
        return difference == 0
    }

    private enum AccessError: LocalizedError {
        case invalidName
        case guestLimit
        case randomUnavailable

        var errorDescription: String? {
            switch self {
            case .invalidName: "Enter a short guest name on one line."
            case .guestLimit: "Remove a guest before inviting another."
            case .randomUnavailable: "The phone could not create an access key. Try again."
            }
        }
    }
}
