import CryptoKit
import Darwin
import Foundation

actor RegionalBundleStorage {
    struct Installed: Identifiable, Sendable {
        let id: UUID
        let manifest: RegionalBundleManifest
        let isUsable: Bool
    }

    struct Edition: Sendable {
        let folder: URL
        let installed: Installed
        let basemap: OfflineMap?

        var places: URL { folder.appendingPathComponent("places.sqlite") }
        var routing: URL { folder.appendingPathComponent("routing", isDirectory: true) }
    }

    static let defaultDirectory = URL.applicationSupportDirectory.appendingPathComponent("RegionalBundles", isDirectory: true)
    private static let lock = NSLock()
    private let directory: URL

    init(directory: URL = RegionalBundleStorage.defaultDirectory) {
        self.directory = directory
    }

    func installedBundles() throws -> [Installed] {
        try Self.storedEditions(in: directory).map(\.installed)
    }

    func damagedBundleFolders() throws -> [UUID] {
        try Self.lock.withLock {
            try Self.bundleFolders(in: directory).compactMap { folder in
                try Task.checkCancellation()
                guard (try? RegionalBundleManifest.read(from: folder.manifest)) == nil else { return nil }
                return folder.id
            }.sorted { $0.uuidString < $1.uuidString }
        }
    }

    func verifyInstalledBundle(_ installed: Installed, checksums: Bool) throws {
        try Self.lock.withLock {
            try Task.checkCancellation()
            guard let folder = try Self.bundleFolders(in: directory).first(where: { $0.id == installed.id }),
                  try RegionalBundleManifest.read(from: folder.manifest) == installed.manifest else {
                throw RegionalBundleManifest.Error.invalidManifest
            }
            let manifest = installed.manifest
            if let basemap = manifest.assets.basemap {
                _ = try Self.validatedBasemap(in: folder.url, id: folder.id, manifest: manifest)
                try Self.verifyArtifact(basemap.asset, from: folder.url.appendingPathComponent(basemap.filename),
                                        checksums: checksums)
            }
            let places = folder.url.appendingPathComponent(manifest.assets.places.filename)
            try Self.verifyArtifact(manifest.assets.places, from: places, checksums: checksums)
            try manifest.validate(places: RegionalPlaceStorage.validateIndex(at: places))
            try Self.verifyRouting(in: folder.url.appendingPathComponent("routing", isDirectory: true),
                                   manifest: manifest, checksums: checksums)
            try Task.checkCancellation()
        }
    }

    func repairTarget(id: UUID, matching manifest: RegionalBundleManifest) throws -> Installed {
        try Self.lock.withLock {
            let folder = try repairTargetFolder(id: id, matching: manifest)
            // A crash after publication can leave the old directory at the staging path.
            removeStagingFolder(folder.url.appendingPathExtension("partial"))
            return Self.storedEdition(folder, manifest: manifest).installed
        }
    }

    func seedRepairAsset(_ expected: RegionalBundleManifest.Asset, for target: Installed, at destination: URL) throws -> Bool {
        try Self.lock.withLock {
            try Task.checkCancellation()
            let files = FileManager.default
            guard destination.isFileURL, destination.lastPathComponent == expected.filename,
                  Self.isDirectory(destination.deletingLastPathComponent()),
                  !files.fileExists(atPath: destination.path),
                  !files.fileExists(atPath: destination.appendingPathExtension("checkpoint").path) else { return false }
            let staging = RegionalDownloadState.Asset.repairSeedDirectory(for: destination)
            do {
                if Self.isDirectory(staging) {
                    try files.removeItem(at: staging)
                }
                let folder = try repairTargetFolder(id: target.id, matching: target.manifest).url
                let assets = target.manifest.assets
                let source: URL
                let prefix: Data
                if expected == assets.routing {
                    (source, prefix) = try Self.routingAssetComponents(in: folder.appendingPathComponent("routing"),
                                                                       manifest: target.manifest)
                } else {
                    guard expected == assets.places || expected == assets.basemap?.asset else { return false }
                    source = folder.appendingPathComponent(expected.filename)
                    prefix = Data()
                }
                try files.createDirectory(at: staging, withIntermediateDirectories: false)
                defer { try? files.removeItem(at: staging) }
                let temporary = staging.appendingPathComponent(expected.filename)
                try Self.writeVerified(expected, from: source, to: temporary, prefix: prefix)
                try Task.checkCancellation()
                return renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return false
            }
        }
    }

    func install(_ source: URL, matchingManifestSHA256: String? = nil, repairTargetID: UUID? = nil) throws -> Installed {
        guard source.isFileURL, repairTargetID == nil || matchingManifestSHA256 != nil else {
            throw RegionalBundleManifest.Error.invalidManifest
        }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        guard accessed || matchingManifestSHA256 != nil else { return try installFolder(source) }
        var coordinationError: NSError?
        var result: Result<Installed, Swift.Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { folder in
            result = Result {
                try installFolder(folder, matchingManifestSHA256: matchingManifestSHA256, repairTargetID: repairTargetID)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw RegionalBundleManifest.Error.invalidManifest }
        return try result.get()
    }

    func remove(_ id: UUID) throws {
        try Self.lock.withLock {
            let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
            guard Self.isDirectory(folder) else { return }
            let removed = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("partial")
            let files = FileManager.default
            try files.moveItem(at: folder, to: removed)
            try? files.removeItem(at: removed)
        }
    }

    static func editions(in directory: URL?) throws -> [Edition] {
        try storedEditions(in: directory).filter(\.installed.isUsable)
    }

    func withInstalledEdition<Value>(_ installed: Installed, perform: (Edition) throws -> Value) throws -> Value {
        try Self.lock.withLock {
            guard let edition = try Self.editions(in: directory).first(where: {
                $0.installed.id == installed.id && $0.installed.manifest == installed.manifest
            }) else { throw RegionalBundleManifest.Error.invalidManifest }
            return try perform(edition)
        }
    }

    private struct BundleFolder {
        let id: UUID
        let url: URL
        var manifest: URL { url.appendingPathComponent("manifest.json") }
    }

    private static func bundleFolders(in directory: URL?) throws -> [BundleFolder] {
        let files = FileManager.default
        guard let directory, files.fileExists(atPath: directory.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            .compactMap { url in
                guard let id = UUID(uuidString: url.lastPathComponent), Self.isDirectory(url) else { return nil }
                return BundleFolder(id: id, url: url)
            }
    }

    private static func storedEditions(in directory: URL?) throws -> [Edition] {
        try bundleFolders(in: directory)
            .compactMap { candidate in
                guard let manifest = try? RegionalBundleManifest.read(from: candidate.manifest) else { return nil }
                return Self.storedEdition(candidate, manifest: manifest)
            }.sorted { lhs, rhs in
                let order = lhs.installed.manifest.region.localizedStandardCompare(rhs.installed.manifest.region)
                return order == .orderedSame
                    ? lhs.installed.id.uuidString < rhs.installed.id.uuidString : order == .orderedAscending
            }
    }

    private static func storedEdition(_ candidate: BundleFolder, manifest: RegionalBundleManifest) -> Edition {
        let id = candidate.id
        let folder = candidate.url
        let basemap = try? Self.validatedBasemap(in: folder, id: id, manifest: manifest)
        let routing = folder.appendingPathComponent("routing", isDirectory: true)
        let isUsable = (manifest.assets.basemap == nil || basemap != nil) && Self.isDirectory(routing)
            && (try? Self.regularFileSize(folder.appendingPathComponent("places.sqlite"))) == manifest.assets.places.byteCount
            && (try? Self.regularFileSize(routing.appendingPathComponent("manifest.json"))) != nil
            && (try? Self.regularFileSize(routing.appendingPathComponent("tiles.tar"))) != nil
        let installed = Installed(id: id, manifest: manifest, isUsable: isUsable)
        return Edition(folder: folder, installed: installed, basemap: basemap)
    }

    private func repairTargetFolder(id: UUID, matching manifest: RegionalBundleManifest) throws -> BundleFolder {
        guard let folder = try Self.bundleFolders(in: directory).first(where: { $0.id == id }),
              try RegionalBundleManifest.read(from: folder.manifest) == manifest else {
            throw RegionalBundleManifest.Error.invalidManifest
        }
        return folder
    }

    private static func verifyRouting(in folder: URL, manifest: RegionalBundleManifest, checksums: Bool) throws {
        let (graph, prefix) = try routingAssetComponents(in: folder, manifest: manifest)
        try verifyArtifact(manifest.assets.routing, from: graph, prefix: prefix, checksums: checksums)
    }

    private static func routingAssetComponents(in folder: URL, manifest: RegionalBundleManifest) throws -> (URL, Data) {
        let asset = manifest.assets.routing
        let invalid = RegionalBundleManifest.Error.invalidArtifact(asset.filename)
        guard isDirectory(folder) else { throw invalid }
        let metadata = folder.appendingPathComponent("manifest.json")
        let size = try regularFileSize(metadata)
        let limit = RegionalBundleManifest.maximumManifestBytes
        guard (1...Int64(limit)).contains(size) else { throw invalid }
        let input = try FileHandle(forReadingFrom: metadata)
        defer { try? input.close() }
        guard let bytes = try input.read(upToCount: limit + 1), bytes.count == size,
              let routing = try? JSONDecoder().decode(RoutingPack.self, from: bytes) else { throw invalid }
        try manifest.validate(routing: routing)

        var length = UInt32(bytes.count).littleEndian
        var prefix = Data("TFKROUTE".utf8)
        withUnsafeBytes(of: &length) { prefix.append(contentsOf: $0) }
        prefix.append(bytes)
        let graph = folder.appendingPathComponent("tiles.tar")
        guard asset.byteCount - Int64(prefix.count) == routing.graphByteCount,
              try regularFileSize(graph) == routing.graphByteCount else { throw invalid }
        try checkRoutingIndex(in: graph, byteCount: routing.graphByteCount, invalid: invalid)
        return (graph, prefix)
    }

    private static func checkRoutingIndex(in file: URL, byteCount: Int64,
                                          invalid: RegionalBundleManifest.Error) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let blockSize = 512
        guard let header = try input.read(upToCount: blockSize), header.count == blockSize else { throw invalid }
        let firstEntry = header.prefix(100).prefix { $0 != 0 }
        // Valhalla can open older local tile archives without a fast index.
        guard firstEntry.elementsEqual("index.bin".utf8) else { return }
        let sizeField = String(decoding: header[124..<136], as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        guard let size = Int64(sizeField, radix: 8), size > 0, size.isMultiple(of: 16),
              size <= byteCount - Int64(blockSize * 3) else { throw invalid }
    }

    private static func verifyArtifact(_ asset: RegionalBundleManifest.Asset, from file: URL, prefix: Data = Data(),
                                       checksums: Bool) throws {
        let invalid = RegionalBundleManifest.Error.invalidArtifact(asset.filename)
        var remaining = asset.byteCount - Int64(prefix.count)
        guard remaining > 0, RegionalDownloadState.regularSize(file) == remaining else { throw invalid }
        guard checksums else { return }
        var hash = SHA256()
        hash.update(data: prefix)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        while remaining > 0 {
            try Task.checkCancellation()
            guard let bytes = try input.read(upToCount: Int(min(remaining, 1024 * 1024))),
                  !bytes.isEmpty else { throw invalid }
            remaining -= Int64(bytes.count)
            hash.update(data: bytes)
        }
        guard (try input.read(upToCount: 1))?.isEmpty != false,
              RegionalDownloadState.hex(hash) == asset.sha256 else { throw invalid }
    }

    private func installFolder(_ source: URL, matchingManifestSHA256: String? = nil, repairTargetID: UUID? = nil) throws -> Installed {
        try Self.lock.withLock {
            try Task.checkCancellation()
            guard Self.isDirectory(source) else { throw RegionalBundleManifest.Error.invalidManifest }
            let files = FileManager.default
            let contents = try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            func sourceFile(_ name: String) throws -> URL {
                guard let file = contents.first(where: { $0.lastPathComponent == name }) else {
                    throw RegionalBundleManifest.Error.invalidArtifact(name)
                }
                return file
            }
            guard let manifestURL = contents.first(where: { $0.lastPathComponent == "manifest.json" }) else {
                throw RegionalBundleManifest.Error.missingManifest(source.lastPathComponent)
            }
            let manifest = try Self.withFileAccess(manifestURL) {
                try RegionalBundleManifest.read(from: manifestURL, matchingSHA256: matchingManifestSHA256)
            }
            let repairTarget = try repairTargetID.map { try repairTargetFolder(id: $0, matching: manifest) }
            var root = directory
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try root.setResourceValues(attributes)
            try removeInterruptedImports()
            let assets = manifest.assets
            let (routeSpace, routeOverflow) = assets.routing.byteCount.multipliedReportingOverflow(by: 2)
            let (placeAndRoute, placeAndRouteOverflow) = assets.places.byteCount.addingReportingOverflow(routeSpace)
            let (needed, totalOverflow) = placeAndRoute.addingReportingOverflow(assets.basemap?.byteCount ?? 0)
            guard !routeOverflow, !placeAndRouteOverflow, !totalOverflow else {
                throw RegionalBundleManifest.Error.invalidManifest
            }
            if let available = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage, available < needed { throw RouteError.storage }

            let id = repairTarget?.id ?? UUID()
            let installed = Installed(id: id, manifest: manifest, isUsable: true)
            let ready = repairTarget?.url ?? root.appendingPathComponent(id.uuidString, isDirectory: true)
            let staging = ready.appendingPathExtension("partial")
            try files.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: staging) }
            if let basemap = assets.basemap {
                _ = try Self.copyVerified(basemap.asset, from: sourceFile(basemap.filename), to: staging)
                _ = try Self.validatedBasemap(in: staging, id: id, manifest: manifest)
            }
            let placeFile = try Self.copyVerified(assets.places, from: sourceFile(assets.places.filename), to: staging)
            let placeMetadata = try RegionalPlaceStorage.validateIndex(at: placeFile)
            try manifest.validate(places: placeMetadata)

            let routeFile = try Self.copyVerified(assets.routing, from: sourceFile(assets.routing.filename), to: staging)
            let routeFolder = staging.appendingPathComponent("routing", isDirectory: true)
            try RegionalRouteStore.stagePack(routeFile, at: routeFolder) { try manifest.validate(routing: $0) }
            try files.removeItem(at: routeFile)
            try JSONEncoder().encode(manifest).write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
            try Task.checkCancellation()
            if repairTarget != nil {
                // The two directories are on the same volume. The installed path always points
                // to a complete bundle and staging holds the former bundle after the swap.
                guard renamex_np(staging.path, ready.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                return installed
            }
            if let existing = try installedBundles().first(where: { $0.isUsable && $0.manifest == manifest }) { return existing }
            try files.moveItem(at: staging, to: ready)
            return installed
        }
    }

    private static func validatedBasemap(in folder: URL, id: UUID, manifest: RegionalBundleManifest) throws -> OfflineMap? {
        guard let basemap = manifest.assets.basemap else { return nil }
        let file = folder.appendingPathComponent(basemap.filename)
        try basemap.asset.validateFile(at: file)
        guard let map = try? OfflineMap(archive: file, title: manifest.region,
                                         regionalBundleID: id, attribution: basemap.attribution,
                                         licenseURL: basemap.licenseURL) else {
            throw RegionalBundleManifest.Error.invalidArtifact(basemap.filename)
        }
        try manifest.validate(basemapBounds: map.bounds)
        return map
    }

    private func removeInterruptedImports() throws {
        for folder in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard folder.pathExtension == "partial", UUID(uuidString: folder.deletingPathExtension().lastPathComponent) != nil,
                  Self.isDirectory(folder) else { continue }
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func removeStagingFolder(_ folder: URL) {
        guard Self.isDirectory(folder) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    private static func withFileAccess<Value>(_ file: URL, read: () throws -> Value) rethrows -> Value {
        let accessed = file.startAccessingSecurityScopedResource()
        defer { if accessed { file.stopAccessingSecurityScopedResource() } }
        return try read()
    }

    private static func copyVerified(_ asset: RegionalBundleManifest.Asset, from: URL, to folder: URL) throws -> URL {
        let to = folder.appendingPathComponent(asset.filename)
        try writeVerified(asset, from: from, to: to)
        return to
    }

    private static func writeVerified(_ asset: RegionalBundleManifest.Asset, from: URL, to: URL,
                                      prefix: Data = Data()) throws {
        let accessed = from.startAccessingSecurityScopedResource()
        defer { if accessed { from.stopAccessingSecurityScopedResource() } }
        let invalid = RegionalBundleManifest.Error.invalidArtifact(asset.filename)
        var remaining = asset.byteCount - Int64(prefix.count)
        guard remaining > 0, try regularFileSize(from) == remaining else { throw invalid }
        guard FileManager.default.createFile(atPath: to.path, contents: nil) else { throw RouteError.storage }
        let input = try FileHandle(forReadingFrom: from)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: to)
        defer { try? output.close() }
        var sha256 = SHA256()
        sha256.update(data: prefix)
        try output.write(contentsOf: prefix)
        while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            remaining -= Int64(bytes.count)
            guard remaining >= 0 else { throw invalid }
            sha256.update(data: bytes)
            try output.write(contentsOf: bytes)
        }
        let digest = sha256.finalize().map { String(format: "%02x", $0) }.joined()
        guard remaining == 0, digest == asset.sha256 else { throw invalid }
        try output.synchronize()
    }

    private static func regularFileSize(_ file: URL) throws -> Int64 {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize else {
            throw RegionalBundleManifest.Error.invalidArtifact(file.lastPathComponent)
        }
        return Int64(size)
    }

    private static func isDirectory(_ folder: URL) -> Bool {
        let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }
}
