import Foundation

struct NearbyPublicWebCredit: Codable, Equatable, Sendable {
    enum Origin: String, Codable, Sendable { case bundled, nearby }

    let publisher: String
    let edition: String
    let rights: String
    let origin: Origin
}

/// Only the app's reviewed, exact pins are served. Personal web captures are stored separately.
enum NearbyPublicWebCatalog {
    struct HiddenEdition: Identifiable {
        let id: String
        let title: String
    }

    private static let sources: [(edition: NearbyPublicWebEdition, reference: NearbyPublicReference)] =
        NearbyPublicWebEdition.editions.map { edition in
            (edition, NearbyPublicReference(entry: edition.entry,
                bundledFile: Bundle.main.url(forResource: edition.entry.id, withExtension: "txt"),
                allowsHiding: true))
        }

    static var references: [NearbyPublicReference] { sources.map(\.reference) }

    static func availableSources() -> [OnlineAskSavedSource] {
        sources.compactMap { edition, reference in
            guard let copy = reference.verifiedCopy(),
                  let text = String(data: copy.data, encoding: .utf8) else { return nil }
            let credit = NearbyPublicWebCredit(
                publisher: edition.publisher, edition: edition.edition, rights: NearbyPublicWebEdition.rights,
                origin: copy.origin == .bundled ? .bundled : .nearby
            )
            return OnlineAskSavedSource(
                citation: OnlineAskCitation(url: edition.source, title: edition.entry.title, excerpt: nil),
                resolvedURL: nil, text: text, note: nil, publicWebCredit: credit
            )
        }
    }

    static func hiddenReceivedEditions() -> [HiddenEdition] {
        sources.compactMap { edition, reference in
            guard reference.isHidden, reference.verifiedCopy() == nil else { return nil }
            return HiddenEdition(id: edition.entry.id, title: edition.entry.title)
        }
    }

    @MainActor
    static func removeReceived(_ source: OnlineAskSavedSource) throws {
        guard source.publicWebCredit?.origin == .nearby,
              let match = sources.first(where: { $0.edition.source == source.id }) else {
            throw NearbyPublicReference.StoreError.invalidReference
        }
        try match.reference.hideReceived()
        notify(id: match.edition.entry.id)
    }

    @MainActor
    static func restoreReceived(_ id: String) throws {
        guard let match = sources.first(where: { $0.edition.entry.id == id }) else {
            throw NearbyPublicReference.StoreError.invalidReference
        }
        try match.reference.allowReceiveAgain()
        notify(id: id)
    }

    @MainActor
    static func notifyIfWebReference(_ id: String) {
        if sources.contains(where: { $0.edition.entry.id == id }) { notify(id: id) }
    }

    @MainActor
    private static func notify(id: String) {
        NotificationCenter.default.post(name: .nearbyPublicWebChanged, object: id)
    }
}

extension Notification.Name {
    static let nearbyPublicWebChanged = Notification.Name("nearbyPublicWebChanged")
}
