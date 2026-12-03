import Foundation

enum NWPSRiverFeed {
    struct Gauge: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let latitude: Double
        let longitude: Double

        var sourceURL: URL {
            let source = URL(string: "https://water.noaa.gov/gauges")!
            return Self.accepts(id) ? source.appendingPathComponent(id.lowercased()) : source
        }

        var isValid: Bool {
            Self.accepts(id) && NWPSRiverFeed.label(name, limit: 240) != nil
                && (-90...90).contains(latitude) && (-180...180).contains(longitude)
                && (latitude != 0 || longitude != 0)
        }

        private static func accepts(_ id: String) -> Bool {
            let bytes = id.utf8
            return bytes.count == 5 && bytes.first.map { (65...90).contains($0) } == true
                && bytes.allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
        }
    }

    struct Reading: Codable, Equatable, Identifiable, Sendable {
        let name: String
        let value: Double
        let unit: String
        var id: String { name + "\n" + unit }
    }

    struct Sample: Codable, Equatable, Sendable {
        let validAt: Date
        let readings: [Reading]
    }

    struct Forecast: Codable, Equatable, Sendable {
        let issuedAt: Date
        let samples: [Sample]

        func nextSample(at date: Date) -> Sample? {
            samples.first { $0.validAt >= date }
        }
    }

    struct Snapshot: Codable, Equatable, Sendable {
        let gauge: Gauge
        let checkedAt: Date
        let observation: Sample?
        let forecast: Forecast?
    }

    enum FeedError: LocalizedError {
        case invalid, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalid: "NOAA returned an unexpected river gauge response."
            case .tooLarge: "The NOAA river gauge response exceeded the download limit."
            }
        }
    }

    private static let base = URL(string: "https://api.water.noaa.gov/nwps/v1/gauges")!
    private static let maximumCatalogBytes = 262_144
    private static let maximumReadingBytes = 1_048_576
    private static let maximumGaugeCount = 20
    private static let maximumForecastSamples = 256
    private static let allowableClockSkew: TimeInterval = 5 * 60

    static func gauges(latitude: Double, longitude: Double, allowMetered: Bool) async throws -> [Gauge] {
        guard let area = SearchArea(latitude: latitude, longitude: longitude) else { throw FeedError.invalid }
        let response = try await NWSHTTPClient.fetch(
            area.endpoint, maximumBytes: maximumCatalogBytes, allowMetered: allowMetered, service: .water
        )
        guard let data = response.body else { throw FeedError.invalid }
        return try decodeGauges(data, latitude: latitude, longitude: longitude)
    }

    static func readings(for gauge: Gauge, allowMetered: Bool) async throws -> Snapshot {
        guard gauge.isValid else { throw FeedError.invalid }
        let endpoint = base.appendingPathComponent(gauge.id).appendingPathComponent("stageflow")
        let response = try await NWSHTTPClient.fetch(
            endpoint, maximumBytes: maximumReadingBytes, allowMetered: allowMetered, service: .water
        )
        guard let data = response.body else { throw FeedError.invalid }
        return try decodeReadings(data, gauge: gauge, checkedAt: response.checkedAt)
    }

    static func gaugeEndpoint(latitude: Double, longitude: Double) -> URL? {
        SearchArea(latitude: latitude, longitude: longitude)?.endpoint
    }

    static func decodeGauges(_ data: Data, latitude: Double, longitude: Double) throws -> [Gauge] {
        guard data.count <= maximumCatalogBytes else { throw FeedError.tooLarge }
        guard let area = SearchArea(latitude: latitude, longitude: longitude),
              let response = try? JSONDecoder().decode(GaugeResponse.self, from: data) else { throw FeedError.invalid }
        let valid = response.gauges.compactMap(\.gauge)
        guard response.gauges.isEmpty || !valid.isEmpty else { throw FeedError.invalid }
        let nearby = valid.filter { area.contains($0) }.map { ($0, area.distanceSquared(to: $0)) }
        let sorted = nearby.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.id < rhs.0.id : lhs.1 < rhs.1
        }
        var seen = Set<String>()
        return Array(sorted.map(\.0).filter { seen.insert($0.id).inserted }.prefix(maximumGaugeCount))
    }

    static func decodeReadings(_ data: Data, gauge: Gauge, checkedAt: Date) throws -> Snapshot {
        guard data.count <= maximumReadingBytes else { throw FeedError.tooLarge }
        guard gauge.isValid, checkedAt.timeIntervalSinceReferenceDate.isFinite,
              let response = try? JSONDecoder().decode(ReadingResponse.self, from: data) else {
            throw FeedError.invalid
        }
        let timestamps = Timestamps()
        let latestPlausibleTime = checkedAt.addingTimeInterval(allowableClockSkew)
        let observations = try response.observed?.samples(timestamps: timestamps) ?? []
        let observation = observations.last { $0.validAt <= latestPlausibleTime }
        let forecasts = try response.forecast?.samples(timestamps: timestamps) ?? []
        var forecast: Forecast?
        if !forecasts.isEmpty {
            guard let issuedAt = timestamps.parse(response.forecast?.issuedTime), issuedAt <= latestPlausibleTime else {
                throw FeedError.invalid
            }
            let next = forecasts.firstIndex { $0.validAt >= checkedAt }
            let samples = next.map { Array(forecasts[$0...].prefix(maximumForecastSamples)) } ?? Array(forecasts.suffix(1))
            forecast = Forecast(issuedAt: issuedAt, samples: samples)
        }
        return Snapshot(gauge: gauge, checkedAt: checkedAt, observation: observation, forecast: forecast)
    }

    private struct SearchArea {
        let latitude: Double
        let longitude: Double
        let latitudeBounds: ClosedRange<Double>
        let longitudeBounds: ClosedRange<Double>

        init?(latitude: Double, longitude: Double) {
            guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
            let lat = (latitude * 100).rounded() / 100
            let lon = (longitude * 100).rounded() / 100
            self.latitude = lat
            self.longitude = lon
            latitudeBounds = max(-90, lat - 0.25)...min(90, lat + 0.25)
            longitudeBounds = max(-180, lon - 0.25)...min(180, lon + 0.25)
        }

        var endpoint: URL {
            var components = URLComponents(url: NWPSRiverFeed.base, resolvingAgainstBaseURL: false)!
            let locale = Locale(identifier: "en_US_POSIX")
            components.queryItems = [
                URLQueryItem(name: "bbox.xmin", value: String(format: "%.2f", locale: locale, longitudeBounds.lowerBound)),
                URLQueryItem(name: "bbox.ymin", value: String(format: "%.2f", locale: locale, latitudeBounds.lowerBound)),
                URLQueryItem(name: "bbox.xmax", value: String(format: "%.2f", locale: locale, longitudeBounds.upperBound)),
                URLQueryItem(name: "bbox.ymax", value: String(format: "%.2f", locale: locale, latitudeBounds.upperBound)),
                URLQueryItem(name: "srid", value: "EPSG_4326")
            ]
            return components.url!
        }

        func contains(_ gauge: Gauge) -> Bool {
            latitudeBounds.contains(gauge.latitude) && longitudeBounds.contains(gauge.longitude)
        }

        func distanceSquared(to gauge: Gauge) -> Double {
            let x = (gauge.longitude - longitude) * cos(latitude * .pi / 180)
            let y = gauge.latitude - latitude
            return x * x + y * y
        }
    }

    private struct GaugeResponse: Decodable {
        struct Record: Decodable {
            let lid: String?
            let name: String?
            let latitude: Double?
            let longitude: Double?

            var gauge: Gauge? {
                guard let lid, let name = NWPSRiverFeed.label(name, limit: 240),
                      let latitude, let longitude else { return nil }
                let gauge = Gauge(id: lid, name: name, latitude: latitude, longitude: longitude)
                return gauge.isValid ? gauge : nil
            }
        }

        let gauges: [Record]
    }

    private struct ReadingResponse: Decodable {
        struct Product: Decodable {
            struct Point: Decodable {
                let validTime: String?
                let generatedTime: String?
                let primary: Double?
                let secondary: Double?
            }

            let issuedTime: String?
            let primaryName: String?
            let primaryUnits: String?
            let secondaryName: String?
            let secondaryUnits: String?
            let data: [Point]?

            func samples(timestamps: Timestamps) throws -> [Sample] {
                // When readings for one timestamp repeat, keep the newest generated value.
                var byTime: [Date: (sample: Sample, generatedAt: Date)] = [:]
                for point in data ?? [] {
                    let readings = [
                        NWPSRiverFeed.reading(point.primary, name: primaryName, unit: primaryUnits),
                        NWPSRiverFeed.reading(point.secondary, name: secondaryName, unit: secondaryUnits)
                    ].compactMap { $0 }
                    guard !readings.isEmpty else { continue }
                    guard let validAt = timestamps.parse(point.validTime) else { throw FeedError.invalid }
                    let generatedAt = timestamps.parse(point.generatedTime) ?? .distantPast
                    guard byTime[validAt].map({ $0.generatedAt <= generatedAt }) ?? true else { continue }
                    let distinct = readings.count == 2 && readings[0].id == readings[1].id ? [readings[0]] : readings
                    byTime[validAt] = (Sample(validAt: validAt, readings: distinct), generatedAt)
                }
                return byTime.values.map(\.sample).sorted { $0.validAt < $1.validAt }
            }
        }

        let observed: Product?
        let forecast: Product?

        private enum CodingKeys: String, CodingKey { case observed, forecast }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.observed) || values.contains(.forecast) else { throw FeedError.invalid }
            observed = try values.decodeIfPresent(Product.self, forKey: .observed)
            forecast = try values.decodeIfPresent(Product.self, forKey: .forecast)
        }
    }

    private struct Timestamps {
        let standard = ISO8601DateFormatter()
        let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()

        func parse(_ input: String?) -> Date? {
            guard let input, input.utf8.count <= 64, !input.hasPrefix("0001-") else { return nil }
            return standard.date(from: input) ?? fractional.date(from: input)
        }
    }

    private static func label(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= limit,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return trimmed
    }

    private static func reading(_ value: Double?, name: String?, unit: String?) -> Reading? {
        guard let value, value.isFinite, abs(value) <= 1_000_000_000,
              ![-999, -9_999, -99_999].contains(value),
              let name = label(name, limit: 80), let unit = label(unit, limit: 32) else { return nil }
        return Reading(name: name, value: value, unit: unit)
    }
}
