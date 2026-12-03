import Foundation

struct NearbyRegionalAsset: Equatable, Sendable {
    enum Kind: Sendable { case places, routing }

    let pin: NearbyPublicManifest
    let kind: Kind
    let title: String
    let manifest: RegionalBundleManifest
    let routeGraphSHA256: String?
}

@MainActor
struct NearbyRegionalCatalog {
    nonisolated static let assets = [
        (id: "seattle-2026-11-21", graph: "52ec446b23e3f5faa069c36c83d554a24540a4746fbbbb314fa89c394f8ef665"),
        (id: "portland-2026-11-21", graph: "a777c672a36d05a3ec2a5cbf9ac81e10bc0e013b7f5c27874d8173a242f4c04b"),
        (id: "seattle-portland-2026-11-29", graph: "cdc5d1ba7c54f60caa58f1b570ca128f6144c5413876a55875a8f18f73ffc1d1"),
        (id: "washington-dc-2026-11-30", graph: "1edf551c45791829bd3b9aa6f9cab0d6c8fe5a55dfee311a44966fc96d2dc830"),
        (id: "new-york-city-2026-12-02", graph: "d37f8cadd3fafa9b169f070861c9c9e2fff0b63ef8c667b4cc153a255ad8578e"),
        (id: "san-francisco-bay-area-2026-12-02", graph: "7a9be61dbeea514c12d8ff3163f1f8faa2db41936b238a52fd8bc4381140cd22"),
        (id: "bay-sacramento-2026-12-02", graph: "987af2e6f55713e8c66fd85bb87b378dbfb295a72b815b7fd2fe871fe1d69d28")
    ].flatMap { item -> [NearbyRegionalAsset] in
        guard let entry = RegionalBundleCatalog.publishedEntries.first(where: { $0.id == item.id }),
              let file = Bundle.main.url(forResource: item.id, withExtension: "json", subdirectory: "NearbyRegional"),
              let size = RegionalDownloadState.regularSize(file),
              (1...Int64(RegionalBundleManifest.maximumManifestBytes)).contains(size),
              let hash = try? RegionalDownloadState.hash(file, byteCount: size),
              RegionalDownloadState.hex(hash) == entry.source.sha256,
              let manifest = try? RegionalBundleManifest.read(from: file), entry.matches(manifest),
              let places = Self.pin("places-" + item.id, for: manifest.assets.places),
              let routing = Self.pin("routing-" + item.id, for: manifest.assets.routing) else { return [] }
        return [
            NearbyRegionalAsset(pin: places, kind: .places, title: "\(manifest.region) place data",
                                manifest: manifest, routeGraphSHA256: nil),
            NearbyRegionalAsset(pin: routing, kind: .routing, title: "\(manifest.region) routing",
                                manifest: manifest, routeGraphSHA256: item.graph)
        ]
    }

    private let places: RegionalPlaceStorage
    private let routes: RegionalRouteStore

    init(places: RegionalPlaceStorage = RegionalPlaceStorage(), routes: RegionalRouteStore = RegionalRouteStore()) {
        self.places = places
        self.routes = routes
    }

    var pins: [NearbyPublicManifest] { Self.assets.map(\.pin) }

    nonisolated static func asset(for pin: NearbyPublicManifest) -> NearbyRegionalAsset? {
        assets.first { $0.pin == pin }
    }

    func needs(_ asset: NearbyRegionalAsset) async -> Bool {
        switch asset.kind {
        case .places:
            if await places.nearbyIndex(for: asset) != nil { return false }
            return await placeCandidates(asset).isEmpty
        case .routing:
            return (try? await routes.nearbyRoutingFolders(for: asset).isEmpty) ?? true
        }
    }

    func reader(_ asset: NearbyRegionalAsset, offset: UInt64) async -> NearbyArchiveReader? {
        let candidates: [URL]
        switch asset.kind {
        case .places: candidates = await placeCandidates(asset)
        case .routing: candidates = (try? await routes.nearbyRoutingFolders(for: asset)) ?? []
        }
        let task = Task.detached(priority: .utility) {
            for candidate in candidates {
                if Task.isCancelled { return nil as NearbyArchiveReader? }
                let reader: NearbyArchiveReader?
                switch asset.kind {
                case .places:
                    reader = try? NearbyArchiveReader(file: candidate, byteCount: UInt64(asset.pin.byteCount),
                                                      offset: offset, verifying: asset.pin.sha256)
                case .routing:
                    reader = try? Self.routingReader(in: candidate, pin: asset.pin, offset: offset)
                }
                if let reader { return reader }
            }
            return nil
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func install(_ asset: NearbyRegionalAsset, from file: URL) async throws {
        switch asset.kind {
        case .places: try await places.installNearbyIndex(asset, from: file)
        case .routing: try await routes.installNearbyPack(asset, from: file)
        }
        NotificationCenter.default.post(name: .nearbyRegionalAssetInstalled, object: nil)
    }

    private func placeCandidates(_ asset: NearbyRegionalAsset) async -> [URL] {
        let nearby = await places.nearbyIndex(for: asset)
        let installed = (try? await places.installedIndexes()) ?? []
        let otherCopies = installed.compactMap { entry -> URL? in
            guard entry.index.file != nearby, (try? asset.manifest.validate(places: entry.metadata)) != nil,
                  RegionalDownloadState.regularSize(entry.index.file) == Int64(asset.pin.byteCount) else { return nil }
            return entry.index.file
        }
        return [nearby].compactMap { $0 } + otherCopies
    }

    private nonisolated static func routingReader(in folder: URL, pin: NearbyPublicManifest,
                                                  offset: UInt64) throws -> NearbyArchiveReader {
        // Import preserves the exact original manifest and graph. Recreate the container header
        // in memory so the bytes can be verified and resumed without a second copy on disk.
        let manifest = folder.appendingPathComponent("manifest.json")
        guard let size = RegionalDownloadState.regularSize(manifest),
              (1...Int64(RegionalBundleManifest.maximumManifestBytes)).contains(size) else {
            throw NearbyArchiveFiles.TransferError.invalidFile
        }
        let input = try FileHandle(forReadingFrom: manifest)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: Int(size) + 1), data.count == size else {
            throw NearbyArchiveFiles.TransferError.invalidFile
        }
        var length = UInt32(size).littleEndian
        var prefix = Data("TFKROUTE".utf8)
        withUnsafeBytes(of: &length) { prefix.append(contentsOf: $0) }
        prefix.append(data)
        return try NearbyArchiveReader(file: folder.appendingPathComponent("tiles.tar"),
                                       byteCount: UInt64(pin.byteCount), offset: offset, prefix: prefix,
                                       verifying: pin.sha256)
    }

    private nonisolated static func pin(_ id: String, for asset: RegionalBundleManifest.Asset) -> NearbyPublicManifest? {
        guard let bytes = Int(exactly: asset.byteCount) else { return nil }
        return NearbyPublicManifest(id: id, byteCount: bytes, sha256: asset.sha256)
    }
}

extension Notification.Name {
    static let nearbyRegionalAssetInstalled = Notification.Name("nearbyRegionalAssetInstalled")
}
