import CryptoKit
import Foundation
import ZIMArchive
import os

struct PortableKitExport: Sendable {
    struct Options: Sendable {
        let packs: [InstalledArchive]
        let regions: [RegionalBundleStorage.Installed]
    }

    struct Review: Sendable {
        let totalBytes: Int64
        let remainingBytes: Int64
        let availableBytes: Int64?
        let reclaimableBytes: Int64

        var shortfall: Int64? {
            availableBytes.map { max(0, max(0, remainingBytes - max(0, $0)) - reclaimableBytes) }
        }
    }

    private struct PackSource {
        let archive: InstalledArchive
        let pack: PublishedPack
        let file: URL
        let termsURL: URL?

        var filename: String { pack.source.lastPathComponent }
    }

    private struct BundleSource {
        let region: RegionalBundleStorage.Installed
        let id: String
        let filenames: [String]
        let guide: PortableKitGuides.Entry
    }

    private struct Plan {
        let packs: [PackSource]
        let bundles: [BundleSource]
        let items: [PortableKitCheckpoint.Item]
        let guides: [(item: PortableKitCheckpoint.Item, data: Data)]
        let transferBytes: Int64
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

    func review(_ options: Options, at destination: URL) async throws -> Review {
        guard destination.isFileURL else { throw ExportError.invalidDestination }
        let accessed = destination.startAccessingSecurityScopedResource()
        defer { if accessed { destination.stopAccessingSecurityScopedResource() } }
        let plan = try await plan(options)
        try Task.checkCancellation()
        return try Self.withDirectory(destination, coordinate: accessed, reading: true) { folder in
            try PortableKitCheckpoint.review(destination: folder, items: plan.items, generated: plan.guides.map(\.item))
        }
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

        let plan = try await plan(options)
        try Task.checkCancellation()
        let checkpoint = try Self.withDirectory(destination, coordinate: accessed) { folder in
            try PortableKitCheckpoint(destination: folder, items: plan.items, generated: plan.guides.map(\.item))
        }

        // Keep the Files scope open across writes and verification. Coordinate the final move
        // separately from the regional actor's writes.
        let totalWork = 2 * Double(plan.transferBytes)
        var completed = 0.0
        func advance(_ count: Int) {
            completed += Double(count)
            progress(min(completed / totalWork, 0.9999))
        }
        progress(0)
        for pack in plan.packs {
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
        for bundle in plan.bundles {
            let start = completed
            let length = Double(bundle.region.manifest.assets.downloadByteCount)
            let folder = checkpoint.content.appendingPathComponent(bundle.id, isDirectory: true)
            let missing = Set(bundle.filenames.filter { checkpoint.missing.contains("\(bundle.id)/\($0)") })
            try await regions.writePortableExport(bundle.region, into: folder, replacingFiles: missing) { fraction in
                progress((start + fraction * length) / totalWork)
            }
            completed += length
        }

        for guide in plan.guides {
            try Task.checkCancellation()
            let file = checkpoint.content.appendingPathComponent(guide.item.filename)
            if !checkpoint.missing.contains(guide.item.filename) {
                do {
                    try ExportReadback.verify(file, byteCount: guide.item.byteCount, sha256: guide.item.sha256) { _ in }
                    continue
                } catch let error as ExportReadback.ChecksumMismatch {
                    // A resumed export may already contain an earlier edition of our instructions.
                    try checkpoint.removeDamagedFile(error.file)
                }
            }
            try guide.data.write(to: file, options: .withoutOverwriting)
        }

        do {
            for pack in plan.packs {
                try ExportReadback.verify(checkpoint.content.appendingPathComponent(pack.filename),
                                          byteCount: pack.pack.sizeEstimate,
                                          sha256: pack.pack.sha256, advance: advance)
            }
            for bundle in plan.bundles {
                let folder = checkpoint.content.appendingPathComponent(bundle.id, isDirectory: true)
                try RegionalBundleStorage.verifyExport(bundle.region, at: folder, advance: advance)
            }
            for guide in plan.guides {
                let file = checkpoint.content.appendingPathComponent(guide.item.filename)
                try ExportReadback.verify(file, byteCount: guide.item.byteCount, sha256: guide.item.sha256) { _ in }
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


    private func plan(_ options: Options) async throws -> Plan {
        guard !options.packs.isEmpty || !options.regions.isEmpty else { throw ExportError.noSelection }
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
            let manifest = region.manifest
            let guide = PortableKitGuides.Entry(title: manifest.region, edition: manifest.dataVersion, location: id,
                                                byteCount: files.reduce(0) { $0 + $1.byteCount },
                                                attribution: manifest.attribution, terms: manifest.licenseURL.absoluteString)
            return BundleSource(region: region, id: id, filenames: files.map(\.filename), guide: guide)
        }
        guard Set(bundles.map(\.id)).count == bundles.count else { throw ExportError.duplicateSelection }
        let bookEntries = packs.map {
            PortableKitGuides.Entry(title: $0.pack.title, edition: $0.pack.version, location: $0.filename,
                                    byteCount: $0.pack.sizeEstimate, attribution: $0.pack.attribution,
                                    terms: $0.termsURL?.absoluteString ?? "")
        }
        let guides = PortableKitGuides.make(books: bookEntries, regions: bundles.map(\.guide)).map { document in
            let digest = SHA256.hash(data: document.data).map { String(format: "%02x", $0) }.joined()
            let item = PortableKitCheckpoint.Item(folder: nil, filename: document.filename,
                                                   byteCount: Int64(document.data.count), sha256: digest)
            return (item: item, data: document.data)
        }
        var total: Int64 = 0
        for bytes in packs.map(\.pack.sizeEstimate) + options.regions.map(\.manifest.assets.downloadByteCount) {
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            guard !overflow else { throw ExportError.insufficientStorage }
            total = sum
        }

        return Plan(packs: packs, bundles: bundles, items: items, guides: guides, transferBytes: total)
    }

    private func packSources() async throws -> [PackSource] {
        let installed = try await library.verificationInventory().archives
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
                    source = PackSource(archive: archive, pack: pack, file: file, termsURL: entry.termsURL)
                    break
                }
            }
            if let source {
                sources.append(source)
            } else if let file = PackCatalog.bundledCopy(for: pack),
                      RegionalDownloadState.regularSize(file) == pack.sizeEstimate {
                let installed = InstalledArchive(id: Self.bundledID(pack.editionKey), title: pack.title,
                                                 byteCount: pack.sizeEstimate, pack: pack)
                sources.append(PackSource(archive: installed, pack: pack, file: file, termsURL: entry.termsURL))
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

    private static func withDirectory<Value>(_ url: URL, coordinate: Bool, reading: Bool = false,
                                             operation: (URL) throws -> Value) throws -> Value {
        guard coordinate else { return try operation(url) }
        var coordinationError: NSError?
        var result: Result<Value, Error>?
        let coordinator = NSFileCoordinator()
        if reading {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { folder in
                result = Result { try operation(folder) }
            }
        } else {
            coordinator.coordinate(writingItemAt: url, options: [], error: &coordinationError) { folder in
                result = Result { try operation(folder) }
            }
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
