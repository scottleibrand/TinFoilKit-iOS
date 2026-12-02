import Foundation

struct RouteNarrationLanguage: RawRepresentable, Identifiable, Hashable, Sendable {
    static let preferenceKey = "routeNarrationLanguage"
    static let englishCode = "en-US"
    static let automatic = Self(validatedValue: "automatic")

    // Narration locales in the pinned iOS routing engine (Valhalla 3.9.2).
    private static let codes = [
        "en-US", "en-AU", "en-GB", "ar-SA", "bg-BG", "ca-ES", "cs-CZ", "da-DK",
        "de-DE", "el-GR", "es-ES", "et-EE", "fi-FI", "fr-FR", "he-IL", "hi-IN",
        "hu-HU", "it-IT", "ja-JP", "ko-KR", "mn-MN", "nb-NO", "nl-NL", "pl-PL",
        "pt-PT", "pt-BR", "ro-RO", "ru-RU", "sk-SK", "sl-SI", "sv-SE", "tr-TR",
        "uk-UA", "vi-VN"
    ]

    static let supported = codes.map { Self(validatedValue: $0) }

    static var current: Self {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .automatic
    }

    let rawValue: String
    var id: String { rawValue }

    init?(rawValue: String) {
        guard rawValue == Self.automatic.rawValue || Self.codes.contains(rawValue) else { return nil }
        self.init(validatedValue: rawValue)
    }

    private init(validatedValue: String) { rawValue = validatedValue }

    func title(in locale: Locale) -> String {
        self == .automatic ? "System" : locale.localizedString(forIdentifier: rawValue) ?? rawValue
    }

    func resolvedCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        guard self == .automatic else { return rawValue }
        for preference in preferredLanguages {
            let locale = Locale(identifier: preference)
            guard let language = locale.language.languageCode?.identifier else { continue }
            if let region = locale.region?.identifier {
                let exact = "\(language)-\(region)"
                if Self.codes.contains(exact) { return exact }
            }
            if let match = Self.codes.first(where: { $0.hasPrefix("\(language)-") }) { return match }
        }
        return Self.englishCode
    }
}
