import CryptoKit
import Foundation

struct DesktopPlaceDraftStore: Sendable {
    struct Draft: Codable, Identifiable, Sendable {
        enum Kind: String, Codable, Sendable { case home, pin }

        let kitID: String
        let kitName: String
        let kind: Kind
        let previous: HouseholdPlace?
        let place: HouseholdPlace
        let coordinates: String

        var id: String {
            let target = kind == .home ? "home" : "pin:" + DesktopHouseholdFiles.desktopID(for: place)
            return SHA256.hash(data: Data((kitID + ":" + target).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
    }

    private let files: DesktopDraftFiles<Draft>

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("DesktopPlaceDrafts",
                                                                                 isDirectory: true)) {
        files = DesktopDraftFiles(directory: directory)
    }

    func drafts() throws -> [Draft] { try files.drafts() }
    func load(id: String) throws -> Draft? { try files.load(id: id) }
    func save(_ draft: Draft) throws { try files.save(draft) }
    func remove(id: String) throws { try files.remove(id: id) }
}

extension DesktopPlaceDraftStore.Draft: DesktopDraftRecord {
    static let description = "desktop place"
    static let maximumBytes = 256_000

    func validate() throws {
        typealias Files = DesktopDraftFiles<Self>
        try Files.validateKitName(kitName)
        // The local edit can still have a blank name or incomplete coordinate text.
        guard Files.validID(kitID), coordinates.utf8.count <= 2_048,
              place.name.utf8.count <= 2_000, place.note.utf8.count <= 32_000,
              (-90...90).contains(place.latitude), (-180...180).contains(place.longitude),
              place.desktopHomeZoom.map({ (0...22).contains($0) }) != false,
              Self.hasValidDesktopID(place) else { throw Files.StoreError.invalidDraft }
        guard let previous else { return }
        guard Self.hasValidDesktopID(previous) else { throw Files.StoreError.invalidDraft }
        switch kind {
        case .home:
            _ = try DesktopHouseholdFiles.homeEditBody(previous)
        case .pin:
            guard DesktopHouseholdFiles.desktopID(for: previous) == DesktopHouseholdFiles.desktopID(for: place) else {
                throw Files.StoreError.invalidDraft
            }
            _ = try DesktopHouseholdFiles.pinEditBody(previous)
        }
    }

    private static func hasValidDesktopID(_ place: HouseholdPlace) -> Bool {
        place.desktopPinID.map { $0 == DesktopHouseholdFiles.desktopID(for: place) } ?? true
    }
}
