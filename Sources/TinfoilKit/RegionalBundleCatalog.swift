import Foundation

enum RegionalBundleCatalog {
    struct Entry: Identifiable, Sendable {
        let id: String
        let region: String
        let edition: String
        let byteCount: Int64
        let source: RegionalBundleDownloadSource
        let bounds: RoutingPack.Bounds?
        private(set) var setupStorageBytes: Int64

        init(id: String, region: String, edition: String, byteCount: Int64,
             source: RegionalBundleDownloadSource, bounds: RoutingPack.Bounds? = nil,
             pinnedManifestFile: URL? = nil) {
            self.id = id
            self.region = region
            self.edition = edition
            self.byteCount = byteCount
            self.source = source
            self.bounds = bounds
            // Without a verified manifest, the routing asset could account for the entire transfer.
            setupStorageBytes = RegionalBundleDownload.requiredStorageBytes(
                downloadBytes: byteCount, routingBytes: byteCount, remainingBytes: byteCount
            ) ?? .max
            if let pinnedManifestFile,
               let manifest = try? RegionalBundleManifest.read(from: pinnedManifestFile, matchingSHA256: source.sha256),
               matches(manifest) {
                setupStorageBytes = RegionalBundleDownload.requiredStorageBytes(
                    downloadBytes: byteCount, routingBytes: manifest.assets.routing.byteCount, remainingBytes: byteCount
                ) ?? .max
            }
        }

        func matches(_ manifest: RegionalBundleManifest) -> Bool {
            guard manifest.schemaVersion == 2, manifest.assets.basemap != nil,
                  manifest.region == region, manifest.dataVersion == edition,
                  bounds.map({ $0 == manifest.bounds }) ?? true else { return false }
            var total: Int64 = 0
            for asset in manifest.assets.downloadFiles {
                let (sum, overflow) = total.addingReportingOverflow(asset.byteCount)
                guard asset.byteCount > 0, !overflow else { return false }
                total = sum
            }
            return total == byteCount
        }
    }

    static func covering(_ origin: MapRoute.Point, _ destination: MapRoute.Point,
                         in candidates: [Entry] = entries) -> [Entry] {
        candidates.filter { entry in
            guard let bounds = entry.bounds, bounds.isValid else { return false }
            return bounds.contains(origin) && bounds.contains(destination)
        }.sorted { ($0.byteCount, $0.id) < ($1.byteCount, $1.id) }
    }

    static func covering(_ point: MapRoute.Point?, in candidates: [Entry] = entries) -> [Entry] {
        guard let point else { return [] }
        return covering(point, point, in: candidates)
    }

    static var entries: [Entry] {
        #if DEBUG
        if let fixture = fixtureEntry(arguments: ProcessInfo.processInfo.arguments) { return [fixture] }
        #endif
        return publishedEntries
    }

    static let publishedEntries: [Entry] = [
        published(
            id: "seattle-2026-11-21", region: "Seattle area", edition: "2026-11-21T00:00:00Z",
            byteCount: 318_339_726, sha256: "3480364f81f25611121baf9a22b9f0ad1a5a9952169e10594caa9ebfac80a352",
            bounds: .init(west: -122.462, south: 47.394, east: -122.005, north: 47.831)
        ),
        published(
            id: "portland-2026-11-21", region: "Portland area", edition: "2026-11-21T00:00:00Z",
            byteCount: 293_367_270, sha256: "c914c7a343e71e313bd8b9e26605622149b65fde713ce82a969b70f120418665",
            bounds: .init(west: -122.965, south: 45.334, east: -122.362, north: 45.675)
        ),
        published(
            id: "seattle-portland-2026-11-29", region: "Seattle–Portland corridor", edition: "2026-11-29T21:21:19Z",
            byteCount: 1_156_269_356, sha256: "e96a25e1f4d38c8dab6d1e6496dda902cdbd4419f2dca624fadafaa570e326aa",
            bounds: .init(west: -123.22, south: 45.30, east: -121.90, north: 47.90)
        ),
        published(
            id: "washington-dc-2026-11-30", region: "Washington, DC area", edition: "2026-11-30T21:26:17Z",
            byteCount: 322_291_347, sha256: "5ed76a8e1b7710f7b3d9638022901d44aaa8ecb2b44bf2af155b1e85e2031d07",
            bounds: .init(west: -77.28, south: 38.72, east: -76.83, north: 39.07)
        ),
        published(
            id: "new-york-city-2026-12-02", region: "New York City area", edition: "2026-12-01T20:58:13Z",
            byteCount: 626_886_261, sha256: "90844cae2d24d3981a5e47e86236128f03310c936ed21e88a911df69486ce5c1",
            bounds: .init(west: -74.359, south: 40.48, east: -73.671, north: 40.96)
        ),
        published(
            id: "san-francisco-bay-area-2026-12-02", region: "San Francisco Bay Area", edition: "2026-12-01T20:58:13Z",
            byteCount: 683_604_929, sha256: "04abbb7cd9f19b91a337387e376f623e3ba890a26e1375a104641d88c82c6396",
            bounds: .init(west: -123.05, south: 37.15, east: -121.65, north: 38.35)
        ),
        published(
            id: "bay-sacramento-2026-12-02", region: "Bay Area–Sacramento corridor", edition: "2026-12-01T20:58:13Z",
            byteCount: 1_003_555_570, sha256: "a372d87c47de340278764816f929468454e46e30d80aa0102e994f2ce918de07",
            bounds: .init(west: -123.05, south: 37.15, east: -121.15, north: 38.85)
        )
    ].compactMap { $0 }

    private static func published(id: String, region: String, edition: String, byteCount: Int64,
                                  sha256: String, bounds: RoutingPack.Bounds) -> Entry? {
        let url = "https://github.com/scottleibrand/TinFoilKit-iOS/releases/download/region-\(id)/manifest.json"
        guard let source = try? RegionalBundleDownloadSource(url: url, sha256: sha256) else { return nil }
        let pinnedManifestFile = Bundle.main.url(forResource: id, withExtension: "json", subdirectory: "NearbyRegional")
        return Entry(id: id, region: region, edition: edition, byteCount: byteCount, source: source, bounds: bounds,
                     pinnedManifestFile: pinnedManifestFile)
    }

    #if DEBUG
    static func fixtureEntry(arguments: [String]) -> Entry? {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }

        guard let address = value("-regionalCatalogFixtureURL"),
              let digest = value("-regionalCatalogFixtureSHA256"),
              let size = value("-regionalCatalogFixtureBytes"),
              let byteCount = Int64(size), byteCount > 0,
              let source = try? RegionalBundleDownloadSource(url: address, sha256: digest),
              let host = URLComponents(string: address)?.percentEncodedHost,
              ["127.0.0.1", "[::1]", "::1"].contains(host),
              source.url.lastPathComponent == "manifest.json", source.url.query == nil else { return nil }
        return Entry(id: "synthetic-regional-fixture", region: "Synthetic region", edition: "fixture-v1",
                     byteCount: byteCount, source: source,
                     bounds: value("-regionalCatalogFixtureBounds").flatMap(fixtureBounds))
    }

    private static func fixtureBounds(_ text: String) -> RoutingPack.Bounds? {
        let coordinates = text.split(separator: ",", omittingEmptySubsequences: false)
        let values = coordinates.compactMap { Double($0) }
        guard coordinates.count == 4, values.count == 4 else { return nil }
        let bounds = RoutingPack.Bounds(west: values[0], south: values[1], east: values[2], north: values[3])
        return bounds.isValid ? bounds : nil
    }
    #endif
}
