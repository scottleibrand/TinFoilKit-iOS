import CryptoKit
import Foundation

extension RegionalBundleStorage {
    static func canExport(_ installed: Installed) -> Bool {
        ShareableRegionalBundle(installed: installed) != nil
    }

    static func portableExportID(_ installed: Installed) -> String? {
        ShareableRegionalBundle(installed: installed)?.id
    }

    static func portableExportFiles(_ installed: Installed) throws -> [(filename: String, byteCount: Int64, sha256: String)] {
        guard let bundle = ShareableRegionalBundle(installed: installed) else {
            throw RegionalBundleExportError.unlistedEdition
        }
        return bundle.files(for: installed.manifest.assets)
    }

    func writePortableExport(_ installed: Installed, into folder: URL, replacingFiles: Set<String>,
                             progress: @escaping @Sendable (Double) -> Void) throws {
        try Task.checkCancellation()
        guard let bundle = ShareableRegionalBundle(installed: installed) else {
            throw RegionalBundleExportError.unlistedEdition
        }
        try withInstalledEdition(installed) { edition in
            try bundle.validateDestination(folder, for: edition)
            try bundle.writeFiles(edition, to: folder, replacingFiles: replacingFiles, progress: progress)
        }
        progress(1)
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

    private var metadataFiles: [(filename: String, data: Data)] {
        [("manifest.json", manifest), ("NOTICE.md", notice)]
    }

    init?(installed: RegionalBundleStorage.Installed) {
        guard installed.isUsable,
              let entry = RegionalBundleCatalog.publishedEntries.first(where: { $0.matches(installed.manifest) }),
              let manifestFile = Bundle.main.url(forResource: entry.id, withExtension: "json", subdirectory: "NearbyRegional"),
              let manifest = try? Self.readSmallFile(manifestFile),
              Self.hex(SHA256.hash(data: manifest)) == entry.source.sha256,
              let decoded = try? JSONDecoder().decode(RegionalBundleManifest.self, from: manifest),
              decoded == installed.manifest else { return nil }
        // The catalog ID uses the publication date. The edition records the source timestamp.
        guard let publicationSuffix = entry.id.range(of: #"-[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression),
              let noticeFile = Bundle.main.url(forResource: String(entry.id[..<publicationSuffix.lowerBound]) + "-NOTICE",
                                               withExtension: "md", subdirectory: "NearbyRegional"),
              let notice = try? Self.readSmallFile(noticeFile) else { return nil }
        self.id = entry.id
        self.manifest = manifest
        self.notice = notice
    }

    func files(for assets: RegionalBundleManifest.Assets) -> [(filename: String, byteCount: Int64, sha256: String)] {
        assets.downloadFiles.map { ($0.filename, $0.byteCount, $0.sha256) }
            + metadataFiles.map { ($0.filename, Int64($0.data.count), Self.hex(SHA256.hash(data: $0.data))) }
    }

    func validateDestination(_ destination: URL, for edition: RegionalBundleStorage.Edition) throws {
        let destinationPath = destination.standardizedFileURL.resolvingSymlinksInPath().path
        let sourcePath = edition.folder.standardizedFileURL.resolvingSymlinksInPath().path
        let properties = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard destination.isFileURL, properties.isDirectory == true, properties.isSymbolicLink == false,
              destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath + "/") else {
            throw RegionalBundleExportError.invalidDestination
        }
    }

    func stage(_ edition: RegionalBundleStorage.Edition, in destination: URL, progress: (Double) -> Void) throws -> URL {
        try Task.checkCancellation()
        try validateDestination(destination, for: edition)
        let assets = edition.installed.manifest.assets
        let total = assets.downloadByteCount
        if let available = try destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage {
            let (needed, overflow) = total.addingReportingOverflow(Int64(manifest.count + notice.count))
            guard !overflow, available >= needed else { throw RegionalBundleExportError.insufficientStorage }
        }
        let files = FileManager.default
        let staging = destination.appendingPathComponent(".tinfoilkit-export-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        var complete = false
        defer { if !complete { try? files.removeItem(at: staging) } }
        try writeFiles(edition, to: staging, replacingFiles: Set(self.files(for: assets).map(\.filename)),
                       progress: progress)
        complete = true
        return staging
    }

    func writeFiles(_ edition: RegionalBundleStorage.Edition, to folder: URL, replacingFiles: Set<String>,
                    progress: (Double) -> Void) throws {
        let assets = edition.installed.manifest.assets
        guard replacingFiles.isSubset(of: Set(files(for: assets).map(\.filename))) else {
            throw RegionalBundleExportError.invalidDestination
        }
        let total = assets.downloadByteCount
        var written = assets.downloadFiles.filter { !replacingFiles.contains($0.filename) }
            .reduce(Int64(0)) { $0 + $1.byteCount }
        func advance(_ count: Int) {
            written += Int64(count)
            if written < total { progress(Double(written) / Double(total)) }
        }
        progress(Double(written) / Double(total))
        if let basemap = assets.basemap, replacingFiles.contains(basemap.filename) {
            guard let map = edition.basemap else {
                throw RegionalBundleManifest.Error.invalidArtifact(basemap.asset.filename)
            }
            try Self.write(basemap.asset, from: map.archive, to: folder, advance: advance)
        }
        if replacingFiles.contains(assets.places.filename) {
            try Self.write(assets.places, from: edition.places, to: folder, advance: advance)
        }
        if replacingFiles.contains(assets.routing.filename) {
            let routingManifest = try Self.readSmallFile(edition.routing.appendingPathComponent("manifest.json"))
            var routingLength = UInt32(routingManifest.count).littleEndian
            var routingPrefix = Data("TFKROUTE".utf8)
            withUnsafeBytes(of: &routingLength) { routingPrefix.append(contentsOf: $0) }
            routingPrefix.append(routingManifest)
            try Self.write(assets.routing, from: edition.routing.appendingPathComponent("tiles.tar"),
                           prefix: routingPrefix, to: folder, advance: advance)
        }
        guard written == total else { throw RegionalBundleManifest.Error.invalidManifest }
        try Task.checkCancellation()
        for (filename, data) in metadataFiles where replacingFiles.contains(filename) {
            try data.write(to: folder.appendingPathComponent(filename), options: .withoutOverwriting)
        }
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
        for (filename, expected) in metadataFiles {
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
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        try Data().write(to: target, options: .withoutOverwriting)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: target) } }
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
        complete = true
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
