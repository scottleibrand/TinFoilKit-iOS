import Foundation

enum OfflineAskIntent: Equatable, Sendable {
    case reference
    case service(NearbyServiceQuestion, routeMode: HomeRouteQuestion.Mode?)
    case serviceAt(NearbyServiceQuestion, origin: String?, routeMode: HomeRouteQuestion.Mode?)
    case destination(HomeRouteQuestion)
    case place(HomeRouteQuestion)

    static func parse(_ question: String) -> Self {
        let route = HomeRouteQuestion.parse(question)
        if route?.origin == nil, let service = NearbyServiceQuestion.parseDirections(question)
            ?? route.flatMap({ NearbyServiceQuestion.parse($0.rawDestination) }) {
            return .service(service, routeMode: route?.mode ?? .choose)
        }
        if let route { return .destination(route) }
        if let service = NearbyServiceQuestion.parse(question) { return .service(service, routeMode: nil) }
        if let place = HomeRouteQuestion.parseLookup(question) { return .place(place) }
        return .reference
    }

    var canUseHouseholdNotes: Bool {
        switch self {
        case .reference: true
        case let .destination(route): route.allowsLibraryFallback
        case .service, .serviceAt, .place: false
        }
    }
}

struct HomeRouteQuestion: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case walking, driving, choose
    }

    let mode: Mode
    let destination: String
    let rawDestination: String
    let allowsLibraryFallback: Bool
    let origin: String?

    static func parse(_ question: String) -> Self? {
        guard question.utf8.count <= 512 else { return nil }
        let text = question.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for prefix in prefixes {
            guard let span = text.range(of: prefix.text, options: [.anchored, .caseInsensitive], locale: locale) else {
                continue
            }
            let suffix = text[span.upperBound...]
            guard let end = suffix.lastIndex(where: { !" ?!.".contains($0) }) else { return nil }
            let raw = String(suffix[...end])
            // Leave compound questions with ordinary Ask.
            guard !raw.contains(where: { "?!;".contains($0) }),
                  raw.range(of: compoundClause, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
            if prefix.hasOrigin {
                guard let separator = raw.range(of: " to ", options: .caseInsensitive),
                      raw[separator.upperBound...].range(of: " to ", options: .caseInsensitive) == nil else { return nil }
                let origin = String(raw[..<separator.lowerBound])
                guard !normalize(origin).isEmpty else { return nil }
                return endpoint(String(raw[separator.upperBound...]), mode: prefix.mode,
                                origin: homeNames.contains(normalize(origin)) ? nil : origin,
                                allowsLibraryFallback: prefix.allowsLibraryFallback)
            }
            if let separator = raw.range(of: " from ", options: [.backwards, .caseInsensitive]) {
                let origin = String(raw[separator.upperBound...])
                guard !normalize(origin).isEmpty else { return nil }
                return endpoint(String(raw[..<separator.lowerBound]), mode: prefix.mode,
                                origin: homeNames.contains(normalize(origin)) ? nil : origin,
                                allowsLibraryFallback: prefix.allowsLibraryFallback)
            }
            return endpoint(raw, mode: prefix.mode, allowsLibraryFallback: prefix.allowsLibraryFallback)
        }
        return nil
    }

    static func parseLookup(_ question: String) -> Self? {
        guard question.utf8.count <= 512 else { return nil }
        let text = question.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ?!."))
        for prefix in ["show me ", "show ", "find ", "locate "] {
            guard let start = text.range(of: prefix, options: [.anchored, .caseInsensitive]) else { continue }
            for suffix in [" on the map", " on map"] {
                guard let end = text.range(of: suffix, options: [.backwards, .anchored, .caseInsensitive]),
                      start.upperBound < end.lowerBound else { continue }
                let name = String(text[start.upperBound..<end.lowerBound])
                guard !name.contains(where: { "?!;".contains($0) }),
                      name.range(of: compoundClause, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
                return endpoint(name)
            }
        }
        return nil
    }

    static func endpoint(_ raw: String, mode: Mode = .choose, origin: String? = nil,
                         allowsLibraryFallback: Bool = false) -> Self? {
        let normalized = normalize(raw)
        guard !normalized.isEmpty else { return nil }
        return Self(mode: mode, destination: normalized, rawDestination: raw,
                    allowsLibraryFallback: allowsLibraryFallback, origin: origin)
    }

    var refersToHome: Bool {
        Self.homeNames.contains(destination)
    }

    func matchingPins(in names: [String]) -> [Int] {
        let normalized = names.map(Self.normalize)
        let exact = normalized.indices.filter { normalized[$0] == destination }
        guard exact.isEmpty, let prefix = ["my ", "our ", "the "].first(where: { destination.hasPrefix($0) }) else {
            return exact
        }
        let alias = destination.dropFirst(prefix.count)
        return normalized.indices.filter { normalized[$0] == alias }
    }

    func matchesName(_ name: String) -> Bool {
        Self.normalize(name) == destination
    }

    var isStreetAddress: Bool {
        let words = destination.split(separator: " ")
        return words.count >= 2 && words[0].first?.isNumber == true && words.dropFirst().contains {
            $0.contains(where: \.isLetter)
        }
    }

    func matchesAddress(_ address: String) -> Bool {
        let sought = Self.addressParts(destination)
        let actual = Self.addressParts(address)
        return isStreetAddress && sought.allSatisfy { !$0.isEmpty } && actual.starts(with: sought)
    }

    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let homeNames: Set<String> = ["home", "my home", "our home", "saved home"]
    private static let prefixes: [(text: String, mode: Mode, hasOrigin: Bool, allowsLibraryFallback: Bool)] = [
        ("walk from ", .walking, true, false),
        ("drive from ", .driving, true, false),
        ("how do i walk from ", .walking, true, false),
        ("how do i drive from ", .driving, true, false),
        ("directions from ", .choose, true, false),
        ("how do i get from ", .choose, true, true),
        ("directions to ", .choose, false, false),
        ("how do i get to ", .choose, false, true)
    ]
    private static let compoundClause = #"(?:\.\s+|,\s+and\s+)(?:(?:is|are|can|could|do|does|will|would)\s+(?:i|we|it|you|they|there)|(?:tell|show)\s+me|(?:what|where|when|why|how)\s+(?:is|are|do|can|should))\b"#

    private static func addressParts(_ address: String) -> [String] {
        address.split(separator: ",", omittingEmptySubsequences: false).map { normalize(String($0)) }
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ?!."))
    }
}
