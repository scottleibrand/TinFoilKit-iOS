import Foundation
import ZIMArchive

enum PortableKitSelection {
    enum Preset: String, CaseIterable, Identifiable {
        case essentials, essentialsAndMaps, everything

        var id: String { rawValue }

        var title: String {
            switch self {
            case .essentials: "Essentials"
            case .essentialsAndMaps: "Essentials + maps"
            case .everything: "Everything"
            }
        }
    }

    static func options(_ available: PortableKitExport.Options, preset: Preset, fitting budget: Int64? = nil)
        -> PortableKitExport.Options {
        let books = PackCatalog.entries.compactMap { entry -> (archive: InstalledArchive, section: PackCatalog.Section)? in
            guard entry.allowsArchiveSharing, let archive = available.packs.first(where: {
                $0.pack == entry.pack && packBytes($0) != nil
            }) else { return nil }
            return (archive, entry.section)
        }
        let essentials = books.filter { $0.section == .essentials }.map(\.archive)
        let starterID = "tinfoil-kit-offline-starter"
        let orderedEssentials = essentials.filter { $0.pack?.id == starterID }
            + essentials.filter { $0.pack?.id != starterID }

        var remaining = budget.map { max(0, $0) }
        func fits(_ bytes: Int64) -> Bool {
            guard let allowance = remaining else { return true }
            guard bytes <= allowance else { return false }
            remaining = allowance - bytes
            return true
        }
        var selectedBooks = orderedEssentials.filter { fits($0.byteCount) }
        var selectedRegions: [RegionalBundleStorage.Installed] = []
        if preset != .essentials {
            // Smaller regions go first so a tight budget can still copy useful regional coverage.
            let regions = available.regions.compactMap { region in
                regionBytes(region).map { (region: region, bytes: $0) }
            }.sorted {
                ($0.bytes, $0.region.manifest.region, $0.region.id.uuidString) <
                    ($1.bytes, $1.region.manifest.region, $1.region.id.uuidString)
            }
            selectedRegions = regions.filter { fits($0.bytes) }.map(\.region)
        }
        if preset == .everything {
            selectedBooks += books.filter { $0.section != .essentials && fits($0.archive.byteCount) }.map(\.archive)
        }
        return .init(packs: selectedBooks, regions: selectedRegions)
    }

    static func contentBytes(_ options: PortableKitExport.Options) -> Int64? {
        total(options.packs.map(packBytes) + options.regions.map(regionBytes))
    }

    private static func packBytes(_ archive: InstalledArchive) -> Int64? {
        guard archive.byteCount > 0, archive.pack?.sizeEstimate == archive.byteCount else { return nil }
        return archive.byteCount
    }

    private static func regionBytes(_ region: RegionalBundleStorage.Installed) -> Int64? {
        guard let files = try? RegionalBundleStorage.portableExportFiles(region) else { return nil }
        return total(files.map { $0.byteCount })
    }

    private static func total(_ sizes: [Int64?]) -> Int64? {
        var bytes: Int64 = 0
        for size in sizes {
            guard let size, size > 0 else { return nil }
            let (sum, overflow) = bytes.addingReportingOverflow(size)
            guard !overflow else { return nil }
            bytes = sum
        }
        return bytes
    }
}
