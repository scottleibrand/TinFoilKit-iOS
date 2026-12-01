import Foundation
import ZIMArchive

enum PortableLibraryFolder {
    struct Match: Identifiable, Sendable {
        let pack: PublishedPack
        let file: URL
        let bytes: Int64

        var id: String { pack.editionKey }
    }

    struct RegionalMatch: Identifiable, Sendable {
        let entry: RegionalBundleCatalog.Entry
        let folder: URL
        let manifest: RegionalBundleManifest

        var id: String { entry.id }
        var bytes: Int64 { entry.byteCount }
    }

    struct Scan: Sendable {
        let packs: [Match]
        let regions: [RegionalMatch]
    }

    static func scan(_ folder: URL, catalog: [PublishedPack]) throws -> Scan {
        try Task.checkCancellation()
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        guard isDirectory(folder) else { throw CocoaError(.fileReadUnsupportedScheme) }

        let packs = try catalogPacks(in: folder, catalog: catalog)
        let entries = RegionalBundleCatalog.publishedEntries
        guard !entries.isEmpty else { return Scan(packs: packs, regions: []) }

        let children = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(directoryKeys), options: [.skipsHiddenFiles]
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        var regions: [RegionalMatch] = []
        var matched: Set<String> = []
        for candidate in [folder] + children {
            try Task.checkCancellation()
            guard isDirectory(candidate), let region = matchingRegion(in: candidate, entries: entries),
                  matched.insert(region.id).inserted else { continue }
            regions.append(region)
            if matched.count == entries.count { break }
        }
        return Scan(packs: packs, regions: regions.sorted { ($0.bytes, $0.id) < ($1.bytes, $1.id) })
    }

    private static let directoryKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]

    private static func isDirectory(_ folder: URL) -> Bool {
        guard folder.isFileURL, let values = try? folder.resourceValues(forKeys: directoryKeys) else { return false }
        return values.isDirectory == true && values.isSymbolicLink == false
    }

    private static func catalogPacks(in folder: URL, catalog: [PublishedPack]) throws -> [Match] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var filenames: Set<String> = []
        var matches: [Match] = []
        for pack in catalog {
            try Task.checkCancellation()
            let name = pack.source.lastPathComponent
            guard name.lowercased().hasSuffix(".zim"), !name.contains("/"), !name.contains("\\"),
                  filenames.insert(name).inserted else { continue }
            let file = folder.appendingPathComponent(name)
            guard let info = try? file.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true, let bytes = info.fileSize, bytes > 0 else { continue }
            matches.append(Match(pack: pack, file: file, bytes: Int64(bytes)))
        }
        return matches.sorted { ($0.bytes, $0.id) < ($1.bytes, $1.id) }
    }

    private static func matchingRegion(in folder: URL, entries: [RegionalBundleCatalog.Entry]) -> RegionalMatch? {
        let file = folder.appendingPathComponent("manifest.json")
        guard let candidate = try? RegionalBundleManifest.read(from: file),
              let entry = entries.first(where: { $0.matches(candidate) }),
              let manifest = try? RegionalBundleManifest.read(from: file, matchingSHA256: entry.source.sha256),
              manifest == candidate,
              manifest.assets.downloadFiles.allSatisfy({ asset in
                  (try? asset.validateFile(at: folder.appendingPathComponent(asset.filename))) != nil
              }) else { return nil }
        return RegionalMatch(entry: entry, folder: folder, manifest: manifest)
    }
}
