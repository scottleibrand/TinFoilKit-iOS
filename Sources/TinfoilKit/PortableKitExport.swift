import CryptoKit
import Foundation
import ZIMArchive
import os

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
    private static let activeDestinations = OSAllocatedUnfairLock(initialState: Set<String>())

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
        let directoryKey = destination.standardizedFileURL.resolvingSymlinksInPath().path
        guard Self.activeDestinations.withLock({ $0.insert(directoryKey).inserted }) else {
            throw ExportError.destinationBusy
        }
        defer { Self.activeDestinations.withLock { _ = $0.remove(directoryKey) } }

        let sources = try await packSources()
        let packs = try options.packs.map { archive in
            guard let source = sources.first(where: { $0.archive == archive }) else {
                throw ExportError.unavailable(archive.title)
            }
            return source
        }
        guard Set(packs.map { $0.filename.lowercased() }).count == packs.count,
              Set(options.regions.map(\.id)).count == options.regions.count else { throw ExportError.duplicateSelection }
        var items = packs.map { source in
            PortableKitCheckpoint.Item(folder: nil, filename: source.filename,
                                       byteCount: source.pack.sizeEstimate, sha256: source.pack.sha256)
        }
        let bundles = try options.regions.map { region in
            guard let id = RegionalBundleStorage.portableExportID(region) else {
                throw ExportError.unavailable(region.manifest.region)
            }
            let files = try RegionalBundleStorage.portableExportFiles(region)
            items += files.map {
                PortableKitCheckpoint.Item(folder: id, filename: $0.filename, byteCount: $0.byteCount, sha256: $0.sha256)
            }
            return (region: region, id: id, filenames: files.map(\.filename))
        }
        guard Set(bundles.map(\.id)).count == bundles.count else { throw ExportError.duplicateSelection }
        var total: Int64 = 0
        for bytes in packs.map(\.pack.sizeEstimate) + options.regions.map(\.manifest.assets.downloadByteCount) {
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            guard !overflow else { throw ExportError.insufficientStorage }
            total = sum
        }

        try Task.checkCancellation()
        let checkpoint = try Self.withDirectory(destination, coordinate: accessed) { folder in
            try PortableKitCheckpoint(destination: folder, items: items)
        }

        // Keep the Files scope open across writes and verification. Coordinate the final move
        // separately from the regional actor's writes.
        let totalWork = 2 * Double(total)
        var completed = 0.0
        func advance(_ count: Int) {
            completed += Double(count)
            progress(min(completed / totalWork, 0.9999))
        }
        progress(0)
        for pack in packs {
            let start = completed
            let length = Double(pack.pack.sizeEstimate)
            if checkpoint.missing.contains(pack.filename) {
                try Self.copy(pack, into: checkpoint.content) { fraction in
                    progress((start + fraction * length) / totalWork)
                }
            } else {
                progress((start + length) / totalWork)
            }
            completed += length
        }
        for bundle in bundles {
            let start = completed
            let length = Double(bundle.region.manifest.assets.downloadByteCount)
            let folder = checkpoint.content.appendingPathComponent(bundle.id, isDirectory: true)
            let missing = Set(bundle.filenames.filter { checkpoint.missing.contains("\(bundle.id)/\($0)") })
            try await regions.writePortableExport(bundle.region, into: folder, replacingFiles: missing) { fraction in
                progress((start + fraction * length) / totalWork)
            }
            completed += length
        }

        do {
            for pack in packs {
                try ExportReadback.verify(checkpoint.content.appendingPathComponent(pack.filename),
                                          byteCount: pack.pack.sizeEstimate,
                                          sha256: pack.pack.sha256, advance: advance)
            }
            for bundle in bundles {
                let folder = checkpoint.content.appendingPathComponent(bundle.id, isDirectory: true)
                try RegionalBundleStorage.verifyExport(bundle.region, at: folder, advance: advance)
            }
        } catch let error as ExportReadback.ChecksumMismatch {
            try checkpoint.removeDamagedFile(error.file)
            throw error
        }
        try Task.checkCancellation()
        let result = try Self.withDirectory(destination, coordinate: accessed) { folder in
            try checkpoint.publish(in: folder)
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
        try Data().write(to: target, options: .withoutOverwriting)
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
            try? FileManager.default.removeItem(at: target)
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
        case noSelection, duplicateSelection, invalidDestination, insufficientStorage, destinationBusy
        case unavailable(String), invalidPack(String)

        var errorDescription: String? {
            switch self {
            case .noSelection: "Choose at least one library pack or regional bundle."
            case .duplicateSelection: "Select each pack and regional bundle once."
            case .invalidDestination: "Choose a folder in Files where you can save the offline kit."
            case .insufficientStorage: "Free up space in the selected location and try again."
            case .destinationBusy: "An export is already running in this folder."
            case .unavailable(let title): "\(title) is no longer available for export."
            case .invalidPack(let title): "\(title) did not match its published checksum."
            }
        }
    }
}
