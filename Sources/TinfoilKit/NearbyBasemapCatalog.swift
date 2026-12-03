import Foundation

struct NearbyBasemapEdition: Equatable, Sendable {
    let pin: NearbyPublicManifest
    let title: String
    let bounds: RoutingPack.Bounds
    let attribution: String
    let licenseURL: URL
}

/// Only the exact, reviewed public basemap assets from the published regional releases can travel over Nearby.
@MainActor
struct NearbyBasemapCatalog {
    nonisolated static let editions = [
        edition("seattle-2026-11-21", title: "Seattle area", bytes: 56_567_765,
                digest: "3a9e7dac357d28b9afbe41a778b5f365d9787f2fedcc29192398244b01dfdb53",
                bounds: .init(west: -122.462, south: 47.394, east: -122.005, north: 47.831)),
        edition("portland-2026-11-21", title: "Portland area", bytes: 61_494_058,
                digest: "de8a1e2fb3ea4b45ef9492ca2dd923bc2932bd6c35e1af66d7cf72516c459b8a",
                bounds: .init(west: -122.965, south: 45.334, east: -122.362, north: 45.675)),
        edition("seattle-portland-2026-11-29", title: "Seattle–Portland corridor", bytes: 264_473_142,
                digest: "bb7efbef9ee14cef7c9838e787b6e6f2787221d51a04a6927de30d201e36bf22",
                bounds: .init(west: -123.22, south: 45.30, east: -121.90, north: 47.90)),
        edition("washington-dc-2026-11-30", title: "Washington, DC area", bytes: 60_965_799,
                digest: "1fd925b06ea4f2ae11481d241bb867c00d3beba2c830e13d49eef09b6751f33b",
                bounds: .init(west: -77.28, south: 38.72, east: -76.83, north: 39.07)),
        edition("new-york-city-2026-12-02", title: "New York City area", bytes: 113_019_784,
                digest: "493b49225c26039f4038ba52ac629d54aac6ee8e1a88a5c820f3493acac95edc",
                bounds: .init(west: -74.36, south: 40.4799999, east: -73.67, north: 40.96)),
        edition("san-francisco-bay-area-2026-12-02", title: "San Francisco Bay Area", bytes: 171_190_471,
                digest: "73e46c18c197634e2ef8dc3557784ba07ba3bcc70fbb34cf1a5e1d56046e25fa",
                bounds: .init(west: -123.050001, south: 37.149999, east: -121.649999, north: 38.350001)),
        edition("bay-sacramento-2026-12-02", title: "Bay Area–Sacramento corridor", bytes: 255_000_568,
                digest: "c5a67706dcfe318b598050620631b77764fd30f5e046eea1eecbdbf64de5c779",
                bounds: .init(west: -123.05, south: 37.15, east: -121.15, north: 38.85))
    ].compactMap { $0 }

    private let maps: MapStorage
    private let bundlesDirectory: URL

    init(maps: MapStorage = MapStorage(), bundlesDirectory: URL = RegionalBundleStorage.defaultDirectory) {
        self.maps = maps
        self.bundlesDirectory = bundlesDirectory
    }

    var pins: [NearbyPublicManifest] { Self.editions.map(\.pin) }

    func needs(_ pin: NearbyPublicManifest) async -> Bool {
        guard let edition = Self.edition(for: pin), await maps.nearbyBasemap(edition) == nil else { return false }
        return Self.regionalCandidates(for: pin, in: bundlesDirectory).isEmpty
    }

    func source(_ pin: NearbyPublicManifest) async -> URL? {
        guard let edition = Self.edition(for: pin) else { return nil }
        let received = await maps.nearbyBasemap(edition)?.archive
        let directory = bundlesDirectory
        let task = Task.detached(priority: .utility) {
            let candidates = [received].compactMap { $0 } + Self.regionalCandidates(for: pin, in: directory)
            return candidates.first { url in
                guard !Task.isCancelled, RegionalDownloadState.regularSize(url) == Int64(pin.byteCount),
                      let hash = try? RegionalDownloadState.hash(url, byteCount: Int64(pin.byteCount)) else { return false }
                return RegionalDownloadState.hex(hash) == pin.sha256
            }
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func install(_ pin: NearbyPublicManifest, _ file: URL) async throws {
        guard let edition = Self.edition(for: pin) else { throw NearbyArchiveFiles.TransferError.invalidEdition }
        _ = try await maps.installNearbyBasemap(edition, from: file)
        NotificationCenter.default.post(name: .nearbyBasemapInstalled, object: nil)
    }

    nonisolated static func edition(for pin: NearbyPublicManifest) -> NearbyBasemapEdition? {
        editions.first { $0.pin == pin }
    }

    private nonisolated static func regionalCandidates(for pin: NearbyPublicManifest, in directory: URL) -> [URL] {
        let bundles = (try? RegionalBundleStorage.editions(in: directory)) ?? []
        return bundles.compactMap { entry in
            guard let asset = entry.installed.manifest.assets.basemap, asset.sha256 == pin.sha256,
                  asset.byteCount == Int64(pin.byteCount) else { return nil }
            return entry.basemap?.archive
        }
    }

    private nonisolated static func edition(_ id: String, title: String, bytes: Int, digest: String,
                                            bounds: RoutingPack.Bounds) -> NearbyBasemapEdition? {
        guard let pin = NearbyPublicManifest(id: "basemap-" + id, byteCount: bytes, sha256: digest) else { return nil }
        return NearbyBasemapEdition(pin: pin, title: title, bounds: bounds,
                                    attribution: "© OpenStreetMap contributors · Protomaps · ODbL 1.0",
                                    licenseURL: URL(string: "https://opendatacommons.org/licenses/odbl/1-0/")!)
    }
}

extension Notification.Name {
    static let nearbyBasemapInstalled = Notification.Name("nearbyBasemapInstalled")
}
