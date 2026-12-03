import CryptoKit
import Foundation

extension RegionalBundleStorage {
    static func canExport(_ installed: Installed) -> Bool {
        ShareableRegionalBundle(installed: installed) != nil
    }

    static func verifyExport(_ installed: Installed, at folder: URL, advance: (Int) -> Void) throws {
        try Task.checkCancellation()
        guard let bundle = ShareableRegionalBundle(installed: installed) else {
            throw RegionalBundleExportError.unlistedEdition
        }
        try bundle.verify(at: folder, assets: installed.manifest.assets, advance: advance)
    }

    func export(_ installed: Installed, to destination: URL, verifyDestination: Bool = true,
                progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        try Task.checkCancellation()
        guard let bundle = ShareableRegionalBundle(installed: installed) else {
            throw RegionalBundleExportError.unlistedEdition
        }
        guard destination.isFileURL else { throw RegionalBundleExportError.invalidDestination }
        let accessed = destination.startAccessingSecurityScopedResource()
        defer { if accessed { destination.stopAccessingSecurityScopedResource() } }
        func copy(to folder: URL) throws -> URL {
            let writeScale = verifyDestination ? 0.5 : 1.0
            let staging = try withInstalledEdition(installed) { edition in
                try bundle.stage(edition, in: folder) { progress($0 * writeScale) }
            }
            defer { try? FileManager.default.removeItem(at: staging) }
            if verifyDestination {
                // The source edition can be used again while the destination is read.
                let assets = installed.manifest.assets
                let total = assets.downloadByteCount
                var verified: Int64 = 0
                progress(0.5)
                try bundle.verify(at: staging, assets: assets) { count in
                    verified += Int64(count)
                    if verified < total { progress(0.5 + 0.5 * Double(verified) / Double(total)) }
                }
            }
            let ready = try bundle.publish(staging, in: folder)
            progress(1)
            return ready
        }
        guard accessed else { return try copy(to: destination) }
        var coordinationError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: [], error: &coordinationError) { folder in
            result = Result { try copy(to: folder) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw RegionalBundleExportError.invalidDestination }
        return try result.get()
    }
}

private enum RegionalBundleExportError: LocalizedError {
    case unlistedEdition, invalidDestination, insufficientStorage

    var errorDescription: String? {
        switch self {
        case .unlistedEdition: "Only verified catalog editions with their original notices can be saved as regional bundles."
        case .invalidDestination: "Choose a folder in Files where you can save the regional bundle."
        case .insufficientStorage: "Free up space in the selected location and try again."
        }
    }
}

private struct ShareableRegionalBundle {
    private static let publicationLock = NSLock()
    let id: String
    let manifest: Data
    let notice: Data

    init?(installed: RegionalBundleStorage.Installed) {
        guard installed.isUsable,
              let entry = RegionalBundleCatalog.publishedEntries.first(where: { $0.matches(installed.manifest) }),
              let manifestFile = Bundle.main.url(forResource: entry.id, withExtension: "json", subdirectory: "NearbyRegional"),
              let manifest = try? Self.readSmallFile(manifestFile),
              Self.hex(SHA256.hash(data: manifest)) == entry.source.sha256,
              let decoded = try? JSONDecoder().decode(RegionalBundleManifest.self, from: manifest),
              decoded == installed.manifest else { return nil }
        let dateSuffix = "-" + String(entry.edition.prefix(10))
        guard entry.id.hasSuffix(dateSuffix),
              let noticeFile = Bundle.main.url(forResource: String(entry.id.dropLast(dateSuffix.count)) + "-NOTICE",
                                               withExtension: "md", subdirectory: "NearbyRegional"),
              let notice = try? Self.readSmallFile(noticeFile) else { return nil }
        self.id = entry.id
        self.manifest = manifest
        self.notice = notice
    }

    func stage(_ edition: RegionalBundleStorage.Edition, in destination: URL, progress: (Double) -> Void) throws -> URL {
        try Task.checkCancellation()
        let destinationPath = destination.standardizedFileURL.resolvingSymlinksInPath().path
        let sourcePath = edition.folder.standardizedFileURL.resolvingSymlinksInPath().path
        let properties = try destination.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .volumeAvailableCapacityForImportantUsageKey
        ])
        guard properties.isDirectory == true, properties.isSymbolicLink == false,
              destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath + "/") else {
            throw RegionalBundleExportError.invalidDestination
        }
        let assets = edition.installed.manifest.assets
        let total = assets.downloadByteCount
        if let available = properties.volumeAvailableCapacityForImportantUsage {
            let (needed, overflow) = total.addingReportingOverflow(Int64(manifest.count + notice.count))
            guard !overflow, available >= needed else { throw RegionalBundleExportError.insufficientStorage }
        }
        let files = FileManager.default
        let staging = destination.appendingPathComponent(".tinfoilkit-export-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        var complete = false
        defer { if !complete { try? files.removeItem(at: staging) } }
        let routingManifest = try Self.readSmallFile(edition.routing.appendingPathComponent("manifest.json"))
        var routingLength = UInt32(routingManifest.count).littleEndian
        var routingPrefix = Data("TFKROUTE".utf8)
        withUnsafeBytes(of: &routingLength) { routingPrefix.append(contentsOf: $0) }
        routingPrefix.append(routingManifest)

        var written: Int64 = 0
        func advance(_ count: Int) {
            written += Int64(count)
            if written < total { progress(Double(written) / Double(total)) }
        }
        progress(0)
        if let basemap = assets.basemap {
            guard let map = edition.basemap else {
                throw RegionalBundleManifest.Error.invalidArtifact(basemap.asset.filename)
            }
            try Self.write(basemap.asset, from: map.archive, to: staging, advance: advance)
        }
        try Self.write(assets.places, from: edition.places, to: staging, advance: advance)
        try Self.write(assets.routing, from: edition.routing.appendingPathComponent("tiles.tar"),
                       prefix: routingPrefix, to: staging, advance: advance)
        guard written == total else { throw RegionalBundleManifest.Error.invalidManifest }
        try Task.checkCancellation()
        try manifest.write(to: staging.appendingPathComponent("manifest.json"))
        try notice.write(to: staging.appendingPathComponent("NOTICE.md"))
        complete = true
        return staging
    }

    func publish(_ staging: URL, in destination: URL) throws -> URL {
        try Self.publicationLock.withLock {
            try Task.checkCancellation()
            let files = FileManager.default
            let occupiedNames = Set(try files.contentsOfDirectory(atPath: destination.path).map { $0.lowercased() })
            var name = id
            var suffix = 2
            while occupiedNames.contains(name.lowercased()) {
                name = "\(id)-\(suffix)"
                suffix += 1
            }
            let ready = destination.appendingPathComponent(name, isDirectory: true)
            try Task.checkCancellation()
            try files.moveItem(at: staging, to: ready)
            return ready
        }
    }

    func verify(at folder: URL, assets: RegionalBundleManifest.Assets, advance: (Int) -> Void) throws {
        try Task.checkCancellation()
        let properties = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isFileURL, properties.isDirectory == true, properties.isSymbolicLink == false else {
            throw RegionalBundleExportError.invalidDestination
        }
        for (filename, expected) in [("manifest.json", manifest), ("NOTICE.md", notice)] {
            try ExportReadback.verify(folder.appendingPathComponent(filename), byteCount: Int64(expected.count),
                                      sha256: Self.hex(SHA256.hash(data: expected))) { _ in }
        }
        for asset in assets.downloadFiles {
            try ExportReadback.verify(folder.appendingPathComponent(asset.filename), byteCount: asset.byteCount,
                                      sha256: asset.sha256, advance: advance)
        }
    }

    private static func readSmallFile(_ file: URL) throws -> Data {
        let limit = RegionalBundleManifest.maximumManifestBytes
        guard let size = RegionalDownloadState.regularSize(file), (1...Int64(limit)).contains(size) else {
            throw RegionalBundleManifest.Error.invalidArtifact(file.lastPathComponent)
        }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        guard let bytes = try input.read(upToCount: limit + 1), bytes.count == size else {
            throw RegionalBundleManifest.Error.invalidArtifact(file.lastPathComponent)
        }
        return bytes
    }

    private static func write(_ asset: RegionalBundleManifest.Asset, from file: URL, prefix: Data = Data(),
                              to folder: URL, advance: (Int) -> Void) throws {
        try Task.checkCancellation()
        let mismatch = RegionalBundleManifest.Error.invalidArtifact(asset.filename)
        var remaining = asset.byteCount - Int64(prefix.count)
        guard remaining > 0, RegionalDownloadState.regularSize(file) == remaining else { throw mismatch }
        let target = folder.appendingPathComponent(asset.filename)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw RegionalBundleExportError.invalidDestination
        }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var digest = SHA256()
        if !prefix.isEmpty {
            digest.update(data: prefix)
            try output.write(contentsOf: prefix)
            advance(prefix.count)
        }
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            remaining -= Int64(chunk.count)
            guard remaining >= 0 else { throw mismatch }
            digest.update(data: chunk)
            try output.write(contentsOf: chunk)
            advance(chunk.count)
        }
        guard remaining == 0, hex(digest.finalize()) == asset.sha256 else { throw mismatch }
        try output.synchronize()
        try output.close()
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
