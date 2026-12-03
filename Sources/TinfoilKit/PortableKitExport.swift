import CryptoKit
import Foundation
import ZIMArchive

struct PortableKitExport: Sendable {
    struct Options: Sendable {
        let packs: [InstalledArchive]
        let regions: [RegionalBundleStorage.Installed]
    }

    private struct PackSource {
        let archive: InstalledArchive
        let pack: PublishedPack
        let file: URL

        var filename: String { pack.source.lastPathComponent }
    }

    private let library: InstalledLibrary
    private let regions: RegionalBundleStorage

    init(library: InstalledLibrary = .standard, regions: RegionalBundleStorage = RegionalBundleStorage()) {
        self.library = library
        self.regions = regions
    }

    func available() async throws -> Options {
        let packs = try await packSources()
        let installed = try await regions.installedBundles().filter(RegionalBundleStorage.canExport)
        return Options(packs: packs.map(\.archive), regions: installed)
    }

    func export(_ options: Options, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard !options.packs.isEmpty || !options.regions.isEmpty else { throw ExportError.noSelection }
        guard destination.isFileURL else { throw ExportError.invalidDestination }
        let accessed = destination.startAccessingSecurityScopedResource()
        defer { if accessed { destination.stopAccessingSecurityScopedResource() } }

        let sources = try await packSources()
        let packs = try options.packs.map { archive in
            guard let source = sources.first(where: { $0.archive == archive }) else {
                throw ExportError.unavailable(archive.title)
            }
            return source
        }
        guard Set(packs.map { $0.filename.lowercased() }).count == packs.count,
              Set(options.regions.map(\.id)).count == options.regions.count else { throw ExportError.duplicateSelection }
        for region in options.regions where !RegionalBundleStorage.canExport(region) {
            throw ExportError.unavailable(region.manifest.region)
        }
        var total: Int64 = 0
        for bytes in packs.map(\.pack.sizeEstimate) + options.regions.map(\.manifest.assets.downloadByteCount) {
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            guard !overflow else { throw ExportError.insufficientStorage }
            total = sum
        }

        try Task.checkCancellation()
        let stage = try Self.withDirectory(destination, coordinate: accessed) { folder in
            let properties = try folder.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey, .volumeAvailableCapacityForImportantUsageKey
            ])
            guard properties.isDirectory == true, properties.isSymbolicLink == false else {
                throw ExportError.invalidDestination
            }
            if let available = properties.volumeAvailableCapacityForImportantUsage, available < total {
                throw ExportError.insufficientStorage
            }
            let stage = folder.appendingPathComponent(".tinfoilkit-portable-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
            return stage
        }
        defer { try? FileManager.default.removeItem(at: stage) }

        // The unique staging directory is app-owned. Hold the security scope while writing to it,
        // then coordinate the final move separately from the regional actor's own writes.
        let totalWork = 2 * Double(total)
        var completed = 0.0
        var savedRegions: [(RegionalBundleStorage.Installed, URL)] = []
        func advance(_ count: Int) {
            completed += Double(count)
            progress(min(completed / totalWork, 0.9999))
        }
        progress(0)
        for pack in packs {
            let start = completed
            let length = Double(pack.pack.sizeEstimate)
            try Self.copy(pack, into: stage) { fraction in
                progress((start + fraction * length) / totalWork)
            }
            completed += length
        }
        for region in options.regions {
            let start = completed
            let length = Double(region.manifest.assets.downloadByteCount)
            let folder = try await regions.export(region, to: stage, verifyDestination: false) { fraction in
                progress((start + fraction * length) / totalWork)
            }
            completed += length
            savedRegions.append((region, folder))
        }

        for pack in packs {
            try ExportReadback.verify(stage.appendingPathComponent(pack.filename), byteCount: pack.pack.sizeEstimate,
                                      sha256: pack.pack.sha256, advance: advance)
        }
        for (region, folder) in savedRegions {
            try RegionalBundleStorage.verifyExport(region, at: folder, advance: advance)
        }
        try Task.checkCancellation()
        let result = try Self.withDirectory(destination, coordinate: accessed) { folder in
            guard stage.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path else {
                throw ExportError.invalidDestination
            }
            let files = FileManager.default
            let name = "Tinfoil Kit Offline Kit"
            let occupied = Set(try files.contentsOfDirectory(atPath: folder.path).map { $0.lowercased() })
            var candidate = name
            var suffix = 2
            while occupied.contains(candidate.lowercased()) {
                candidate = "\(name) \(suffix)"
                suffix += 1
            }
            let ready = folder.appendingPathComponent(candidate, isDirectory: true)
            try Task.checkCancellation()
            try files.moveItem(at: stage, to: ready)
            return ready
        }
        progress(1)
        return result
    }

    private func packSources() async throws -> [PackSource] {
        let installed = try await library.archives()
        var sources: [PackSource] = []
        for entry in PackCatalog.entries where entry.allowsArchiveSharing {
            try Task.checkCancellation()
            let pack = entry.pack
            let name = pack.source.lastPathComponent
            guard pack.source.pathExtension.lowercased() == "zim", !name.contains("/"), !name.contains("\\"),
                  pack.sizeEstimate > 0 else { continue }
            var source: PackSource?
            for archive in installed where archive.pack == pack && archive.byteCount == pack.sizeEstimate {
                let file = await library.fileURL(for: archive.id)
                if RegionalDownloadState.regularSize(file) == pack.sizeEstimate {
                    source = PackSource(archive: archive, pack: pack, file: file)
                    break
                }
            }
            if let source {
                sources.append(source)
            } else if let file = PackCatalog.bundledCopy(for: pack),
                      RegionalDownloadState.regularSize(file) == pack.sizeEstimate {
                let installed = InstalledArchive(id: Self.bundledID(pack.editionKey), title: pack.title,
                                                 byteCount: pack.sizeEstimate, pack: pack)
                sources.append(PackSource(archive: installed, pack: pack, file: file))
            }
        }
        return sources
    }

    private static func bundledID(_ key: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(key.utf8)))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private static func copy(_ source: PackSource, into folder: URL, progress: @Sendable (Double) -> Void) throws {
        let incorrect = ExportError.invalidPack(source.pack.title)
        let total = source.pack.sizeEstimate
        guard RegionalDownloadState.regularSize(source.file) == total else { throw incorrect }
        let target = folder.appendingPathComponent(source.filename)
        let input = try FileHandle(forReadingFrom: source.file)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw ExportError.invalidDestination }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var hash = SHA256()
        var remaining = total
        while remaining > 0 {
            try Task.checkCancellation()
            guard let data = try input.read(upToCount: Int(min(remaining, 1024 * 1024))), !data.isEmpty else { throw incorrect }
            hash.update(data: data)
            try output.write(contentsOf: data)
            remaining -= Int64(data.count)
            progress(Double(total - remaining) / Double(total))
        }
        guard try input.read(upToCount: 1)?.isEmpty != false, RegionalDownloadState.hex(hash) == source.pack.sha256 else {
            throw incorrect
        }
        try output.synchronize()
        try output.close()
    }

    private static func withDirectory<Value>(_ url: URL, coordinate: Bool, operation: (URL) throws -> Value) throws -> Value {
        guard coordinate else { return try operation(url) }
        var coordinationError: NSError?
        var result: Result<Value, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { folder in
            result = Result { try operation(folder) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ExportError.invalidDestination }
        return try result.get()
    }

    private enum ExportError: LocalizedError {
        case noSelection, duplicateSelection, invalidDestination, insufficientStorage
        case unavailable(String), invalidPack(String)

        var errorDescription: String? {
            switch self {
            case .noSelection: "Choose at least one library pack or regional bundle."
            case .duplicateSelection: "Select each pack and regional bundle once."
            case .invalidDestination: "Choose a folder in Files where you can save the offline kit."
            case .insufficientStorage: "Free up space in the selected location and try again."
            case .unavailable(let title): "\(title) is no longer available for export."
            case .invalidPack(let title): "\(title) did not match its published checksum."
            }
        }
    }
}
