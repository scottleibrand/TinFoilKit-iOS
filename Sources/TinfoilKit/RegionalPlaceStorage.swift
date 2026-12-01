import Foundation

actor RegionalPlaceStorage {
    struct Installed: Identifiable, Sendable {
        let id: String
        let index: RegionalPlaceIndex
        let metadata: RegionalPlaceIndex.Metadata
        let bundleID: UUID?
    }

    enum NearbyIndexError: LocalizedError {
        case unlisted, invalidFile, checksumMismatch

        var errorDescription: String? {
            switch self {
            case .unlisted: "This place index is outside the Nearby catalog."
            case .invalidFile: "The Nearby place index file is missing, incomplete, or unreadable."
            case .checksumMismatch: "The Nearby place index failed its checksum."
            }
        }
    }

    private let directory: URL
    private let bundleDirectory: URL?
    private let nearbyEditions: [NearbyRegionalAsset]

    init(directory: URL? = nil, bundleDirectory: URL? = nil,
         nearbyEditions: [NearbyRegionalAsset] = NearbyRegionalCatalog.assets.filter { $0.kind == .places }) {
        self.directory = directory ?? URL.applicationSupportDirectory.appendingPathComponent("RegionalPlaces", isDirectory: true)
        self.bundleDirectory = bundleDirectory ?? (directory == nil ? RegionalBundleStorage.defaultDirectory : nil)
        self.nearbyEditions = nearbyEditions.filter { edition in
            let places = edition.manifest.assets.places
            return edition.kind == .places && Int64(edition.pin.byteCount) == places.byteCount &&
                edition.pin.sha256 == places.sha256
        }
    }

    private static let legacyID = "current.sqlite"
    private var latestFile: URL { directory.appendingPathComponent("latest-imported") }
    private var nearbyDirectory: URL { directory.appendingPathComponent("Nearby", isDirectory: true) }

    func current() throws -> Installed? {
        let installed = try installedIndexes()
        if let latest = try? String(contentsOf: latestFile, encoding: .utf8),
           let index = installed.first(where: { $0.id == latest }) {
            return index
        }
        return installed.first { $0.id == Self.legacyID }
            ?? installed.first { !$0.id.hasPrefix("nearby-") }
            ?? installed.first
    }

    func installedIndexes() throws -> [Installed] {
        let files = FileManager.default
        var indexes: [Installed] = []
        if files.fileExists(atPath: directory.path) {
            try? excludeFromBackup()
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            for file in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) {
                let id = file.lastPathComponent
                guard Self.isIndexID(id),
                      let values = try? file.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let index = RegionalPlaceIndex(file: file)
                guard let metadata = try? index.metadata() else { continue }
                indexes.append(Installed(id: id, index: index, metadata: metadata, bundleID: nil))
            }
        }
        for edition in try RegionalBundleStorage.editions(in: bundleDirectory) {
            let index = RegionalPlaceIndex(file: edition.places)
            let bundle = edition.installed
            guard let metadata = try? index.metadata(), (try? bundle.manifest.validate(places: metadata)) != nil else { continue }
            indexes.append(Installed(id: "bundle-\(bundle.id)", index: index, metadata: metadata, bundleID: bundle.id))
        }
        var knownIDs = Set(indexes.map(\.id))
        for edition in nearbyEditions {
            guard let installed = installedNearbyIndex(edition), knownIDs.insert(installed.id).inserted else { continue }
            indexes.append(installed)
        }
        return indexes.sorted { lhs, rhs in
            let comparison = lhs.metadata.region.localizedStandardCompare(rhs.metadata.region)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
    }

    func remove(_ id: Installed.ID) throws {
        let file: URL
        if Self.isIndexID(id) {
            file = directory.appendingPathComponent(id)
        } else if let edition = nearbyEditions.first(where: { nearbyURL($0).lastPathComponent == id }),
                  Self.isLocalDirectory(directory), Self.isLocalDirectory(nearbyDirectory) {
            file = nearbyURL(edition)
        } else {
            return
        }
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    func nearbyIndex(for edition: NearbyRegionalAsset) -> URL? {
        guard nearbyEditions.contains(edition) else { return nil }
        return installedNearbyIndex(edition)?.index.file
    }

    func installNearbyIndex(_ edition: NearbyRegionalAsset, from file: URL) throws {
        guard nearbyEditions.contains(edition) else { throw NearbyIndexError.unlisted }
        let destination = nearbyURL(edition)
        let byteCount = Int64(edition.pin.byteCount)
        guard file.isFileURL, file.standardizedFileURL.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath(),
              RegionalDownloadState.regularSize(file) == byteCount else { throw NearbyIndexError.invalidFile }
        try Task.checkCancellation()
        let hash = try RegionalDownloadState.hash(file, byteCount: byteCount)
        guard RegionalDownloadState.hex(hash) == edition.pin.sha256 else { throw NearbyIndexError.checksumMismatch }
        try edition.manifest.validate(places: Self.validateIndex(at: file))

        let files = FileManager.default
        if files.fileExists(atPath: directory.path), !Self.isLocalDirectory(directory) {
            throw NearbyIndexError.invalidFile
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        guard Self.isLocalDirectory(directory) else { throw NearbyIndexError.invalidFile }
        try excludeFromBackup()
        try files.createDirectory(at: nearbyDirectory, withIntermediateDirectories: true)
        guard Self.isLocalDirectory(nearbyDirectory) else { throw NearbyIndexError.invalidFile }
        guard RegionalDownloadState.regularSize(file) == byteCount else { throw NearbyIndexError.invalidFile }
        try Task.checkCancellation()

        // Nearby exclusively owns the checkpoint. Publish it in one rename so an interrupted installation can resume.
        guard rename(file.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func install(_ source: URL) throws -> Installed {
        guard source.isFileURL, ["sqlite", "sqlite3"].contains(source.pathExtension.lowercased()) else {
            throw RegionalPlaceIndex.IndexError.unsupportedVersion
        }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }

        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try excludeFromBackup()
        let staging = StagingCleanup.beginImport(in: directory, includingLegacyUUIDFiles: true)
        defer { StagingCleanup.endImport(at: staging) }
        func copy(_ file: URL) throws {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw RegionalPlaceIndex.IndexError.unreadable
            }
            try files.copyItem(at: file, to: staging)
        }
        if accessed {
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) {
                do { try copy($0) }
                catch { copyError = error }
            }
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
        } else {
            try copy(source)
        }

        let metadata = try Self.validateIndex(at: staging)
        try Task.checkCancellation()
        let id = "\(UUID().uuidString).sqlite"
        let file = directory.appendingPathComponent(id)
        try files.moveItem(at: staging, to: file)
        do {
            try Data(id.utf8).write(to: latestFile, options: .atomic)
        } catch {
            try? files.removeItem(at: file)
            throw error
        }
        return Installed(id: id, index: RegionalPlaceIndex(file: file), metadata: metadata, bundleID: nil)
    }

    static func validateIndex(at file: URL) throws -> RegionalPlaceIndex.Metadata {
        let candidate = RegionalPlaceIndex(file: file)
        let metadata = try candidate.metadata()
        _ = try candidate.search("TinfoilKitIndexCheck", limit: 1)
        _ = try candidate.nearest(.hospital, to: .init(latitude: 0, longitude: 0), radiusMeters: 1, limit: 1)
        return metadata
    }

    private func excludeFromBackup() throws {
        var folder = directory
        var values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        guard values.isExcludedFromBackup != true else { return }
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    private func installedNearbyIndex(_ edition: NearbyRegionalAsset) -> Installed? {
        let file = nearbyURL(edition)
        guard Self.isLocalDirectory(directory), Self.isLocalDirectory(nearbyDirectory),
              RegionalDownloadState.regularSize(file) == Int64(edition.pin.byteCount) else { return nil }
        let index = RegionalPlaceIndex(file: file)
        guard let metadata = try? index.metadata(), (try? edition.manifest.validate(places: metadata)) != nil else {
            return nil
        }
        return Installed(id: file.lastPathComponent, index: index, metadata: metadata, bundleID: nil)
    }

    private func nearbyURL(_ edition: NearbyRegionalAsset) -> URL {
        nearbyDirectory.appendingPathComponent("nearby-\(edition.pin.sha256).sqlite")
    }

    private static func isLocalDirectory(_ file: URL) -> Bool {
        let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink == false
    }

    private static func isIndexID(_ id: String) -> Bool {
        id == legacyID || (id.hasSuffix(".sqlite") && UUID(uuidString: String(id.dropLast(7))) != nil)
    }
}
