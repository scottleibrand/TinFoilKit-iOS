import Foundation
import ZIMArchive

struct InstalledPackUpdateScan {
    struct Target: Identifiable, Sendable {
        let pack: PublishedPack
        let series: KiwixCatalog.EditionSeries
        var id: String { pack.id }
    }

    struct Result: Identifiable, Sendable {
        let target: Target
        let book: KiwixCatalog.Book?
        let error: String?
        var id: String { target.id }
    }

    static func targets(from archives: [InstalledArchive]) -> [Target] {
        var latest: [String: Target] = [:]
        for archive in archives {
            guard let pack = archive.pack,
                  let series = KiwixCatalog.EditionSeries(archiveURL: pack.source),
                  pack.version == series.baseline,
                  KiwixCatalog.isTrustedArchiveURL(pack.source) || PackCatalog.entries.contains(where: { $0.pack == pack })
            else { continue }
            if let prior = latest[pack.id], prior.series.baseline >= series.baseline { continue }
            latest[pack.id] = Target(pack: pack, series: series)
        }
        return latest.values.sorted { left, right in
            switch left.pack.title.localizedStandardCompare(right.pack.title) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: left.id < right.id
            }
        }
    }

    static func check(
        _ target: Target,
        load: (KiwixCatalog.EditionSeries) async throws -> [KiwixCatalog.Book] = KiwixPublisherClient.newerEditions
    ) async throws -> Result {
        try Task.checkCancellation()
        do {
            let books = try await load(target.series)
            try Task.checkCancellation()
            let newest = target.series.newerBooks(in: books.filter { $0.metalinkURL.pathExtension == "meta4" }).first
            return Result(target: target, book: newest, error: nil)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            try Task.checkCancellation()
            return Result(target: target, book: nil, error: error.localizedDescription)
        }
    }
}
