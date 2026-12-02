import Foundation

enum MapDistanceUnits: String, CaseIterable, Identifiable, Sendable {
    case automatic, metric, imperial

    static let preferenceKey = "mapDistanceUnits"

    static var current: Self {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .automatic
    }

    var id: Self { self }

    var title: String {
        switch self {
        case .automatic: "System"
        case .metric: "Metric"
        case .imperial: "Miles and feet"
        }
    }

    func resolved(locale: Locale = .current) -> Self {
        guard self == .automatic else { return self }
        return locale.measurementSystem == .metric ? .metric : .imperial
    }

    var valhallaUnits: String { resolved() == .imperial ? "miles" : "kilometers" }

    func format(_ meters: Double, locale: Locale = .current) -> String {
        let distance = Measurement(value: meters, unit: UnitLength.meters)
        if self == .automatic {
            return distance.formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
        }
        let unit: UnitLength = switch self {
        case .metric, .automatic: meters < 1_000 ? .meters : .kilometers
        case .imperial: meters < 160.9344 ? .feet : .miles
        }
        return distance.converted(to: unit).formatted(
            .measurement(width: .abbreviated, usage: .asProvided,
                         numberFormatStyle: .number.precision(.fractionLength(0...(unit == .meters || unit == .feet ? 0 : 1))))
                .locale(locale)
        )
    }
}
