import Combine
import Foundation

/// Owns one indexing queue for the app. Views observe progress without owning the work.
@MainActor
public final class LibraryIndexing: ObservableObject {
    public struct Progress {
        public let id: UUID
        public let title: String
        public fileprivate(set) var fraction: Double
    }

    @Published public private(set) var archives: [InstalledArchive] = []
    @Published public private(set) var damagedArchiveIDs: [UUID] = []
    @Published public private(set) var searchable: Set<UUID> = []
    @Published public private(set) var searchRevision = 0
    @Published public private(set) var progress: Progress?
    @Published public private(set) var errors: [UUID: String] = [:]
    @Published public private(set) var refreshError: String?
    @Published public private(set) var searchModes: [UUID: ArchiveSearchMode] = [:]
    @Published public private(set) var indexStorageBytes: [UUID: Int64] = [:]
    @Published public private(set) var changingSearchMode: UUID?

    public var hasPendingIndexes: Bool {
        nextArchive != nil
    }

    private let library: InstalledLibrary
    private var worker: Task<Void, Never>?
    private var activeBuild: (id: UUID, archiveID: UUID, task: Task<Void, Error>)?
    private var completedIndexes: Set<UUID> = []
    private var removing: Set<UUID> = []
    private var inventoryRevision = 0
    private var refreshGeneration = 0
    private var nextSearchUpdate = ContinuousClock.now
    private var processingAllowed = true

    public init(library: InstalledLibrary) {
        self.library = library
    }

    public func setProcessingAllowed(_ allowed: Bool) {
        guard processingAllowed != allowed else { return }
        processingAllowed = allowed
        if allowed {
            startIfNeeded()
        } else {
            activeBuild?.task.cancel()
        }
    }

    public func waitForProcessing() async {
        await worker?.value
    }

    public func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        let revision = inventoryRevision
        do {
            let inventory = try await library.inventory()
            var readable: Set<UUID> = []
            var modes: [UUID: ArchiveSearchMode] = [:]
            var bytes: [UUID: Int64] = [:]
            for archive in inventory.archives {
                let file = await library.fileURL(for: archive.id)
                let index = ArticleIndex(archiveURL: file)
                let mode = index.searchMode(for: archive)
                modes[archive.id] = mode
                bytes[archive.id] = index.storedBytes
                if mode == .fullText, index.hasSearchableIndex { readable.insert(archive.id) }
            }
            guard revision == inventoryRevision, generation == refreshGeneration else { return }
            let archivesChanged = archives != inventory.archives
            archives = inventory.archives
            damagedArchiveIDs = inventory.damaged
            let ids = Set(archives.map(\.id))
            searchModes = modes
            indexStorageBytes = bytes
            let nextSearchable = searchable.intersection(ids).union(readable)
                .filter { modes[$0] != .titlesOnly }
            if archivesChanged || nextSearchable != searchable {
                searchable = nextSearchable
                searchRevision += 1
            }
            completedIndexes.formIntersection(ids)
            errors = errors.filter { ids.contains($0.key) }
            refreshError = nil
            if let activeBuild, !removing.contains(activeBuild.archiveID),
               let current = archives.first(where: { $0.id == activeBuild.archiveID }),
               LibraryIndexQueue.shouldPreempt(current, for: nextArchive) {
                // The builder resumes from its last committed article batch.
                activeBuild.task.cancel()
            }
            startIfNeeded()
        } catch {
            if revision == inventoryRevision, generation == refreshGeneration {
                refreshError = error.localizedDescription
            }
        }
    }

    public func removeArchive(_ id: UUID) async throws {
        guard changingSearchMode != id else { throw SearchModeChangeUnavailable() }
        guard removing.insert(id).inserted else { return }
        defer {
            removing.remove(id)
            startIfNeeded()
        }
        if let activeBuild, activeBuild.archiveID == id {
            activeBuild.task.cancel()
            _ = await activeBuild.task.result
        }
        try await library.removeArchive(id)
        inventoryRevision += 1
        archives.removeAll { $0.id == id }
        searchable.remove(id)
        searchRevision += 1
        completedIndexes.remove(id)
        searchModes[id] = nil
        indexStorageBytes[id] = nil
        errors[id] = nil
        await refresh()
    }

    public func retryFailedIndexes() {
        for archive in archives {
            errors[archive.id] = nil
        }
        startIfNeeded()
    }

    public func setSearchMode(_ mode: ArchiveSearchMode, for id: UUID) async throws {
        guard changingSearchMode == nil, !removing.contains(id),
              let archive = archives.first(where: { $0.id == id }) else { throw SearchModeChangeUnavailable() }
        changingSearchMode = id
        inventoryRevision += 1
        defer {
            changingSearchMode = nil
            startIfNeeded()
        }
        // The SQLite builder uses a shared lock. Let any active archive checkpoint
        // before changing the selected archive's mode and deleting its index.
        if let activeBuild {
            activeBuild.task.cancel()
            _ = await activeBuild.task.result
        }
        let file = await library.fileURL(for: id)
        let index = ArticleIndex(archiveURL: file)
        let result = await Task.detached(priority: .utility) {
            try index.setSearchMode(mode)
        }.result
        inventoryRevision += 1
        if archives.contains(where: { $0.id == id }) {
            let effective = index.searchMode(for: archive)
            searchModes[id] = effective
            indexStorageBytes[id] = index.storedBytes
            if effective == .fullText, index.hasSearchableIndex { searchable.insert(id) }
            else { searchable.remove(id) }
            completedIndexes.remove(id)
            errors[id] = nil
            searchRevision += 1
        }
        try result.get()
    }

    private struct SearchModeChangeUnavailable: LocalizedError {
        var errorDescription: String? { "The archive is unavailable or another search storage change is in progress." }
    }

    private var nextArchive: InstalledArchive? {
        let ids = Set(archives.map(\.id))
        let candidates = archives.filter { archive in
            searchModes[archive.id] != .titlesOnly || archive.replacesArchiveID.map(ids.contains) == true
        }
        return LibraryIndexQueue.next(in: candidates, excluding: completedIndexes.union(errors.keys).union(removing))
    }

    private func startIfNeeded() {
        guard processingAllowed, changingSearchMode == nil, worker == nil else { return }
        worker = Task { await drainQueue() }
    }

    private func drainQueue() async {
        defer {
            progress = nil
            worker = nil
        }
        for archive in archives where completedIndexes.contains(archive.id) {
            guard processingAllowed, changingSearchMode == nil else { return }
            await finishUpdate(archive)
        }
        // Finish smaller packs first so they are searchable while larger editions keep indexing.
        while processingAllowed, changingSearchMode == nil, let archive = nextArchive {
            if searchModes[archive.id] == .titlesOnly {
                completedIndexes.insert(archive.id)
                await finishUpdate(archive)
                continue
            }
            let url = await library.fileURL(for: archive.id)
            guard processingAllowed, changingSearchMode == nil, nextArchive?.id == archive.id else { continue }
            let index = ArticleIndex(archiveURL: url)
            if !index.isReady {
                nextSearchUpdate = .now
                let buildID = UUID()
                let build = Task.detached(priority: .utility) { [weak self] in
                    try index.build(archiveURL: url) { [weak self] fraction in
                        Task { @MainActor in
                            guard let self, self.activeBuild?.id == buildID else { return }
                            let latest = max(self.progress?.fraction ?? 0, fraction)
                            self.progress = Progress(id: archive.id, title: archive.title, fraction: latest)
                            guard fraction > 0, fraction < 1, ContinuousClock.now >= self.nextSearchUpdate else { return }
                            if !self.searchable.contains(archive.id) { self.searchable.insert(archive.id) }
                            self.indexStorageBytes[archive.id] = index.storedBytes
                            self.searchRevision += 1
                            self.nextSearchUpdate = .now + .seconds(1)
                        }
                    }
                }
                activeBuild = (buildID, archive.id, build)
                let result = await build.result
                activeBuild = nil
                progress = nil
                guard !removing.contains(archive.id), changingSearchMode != archive.id,
                      searchModes[archive.id] != .titlesOnly,
                      archives.contains(where: { $0.id == archive.id }) else { continue }
                indexStorageBytes[archive.id] = index.storedBytes
                if case let .failure(error) = result {
                    if !(error is CancellationError) {
                        errors[archive.id] = "Search index unavailable. \(error.localizedDescription)"
                    }
                    if index.hasSearchableIndex { searchable.insert(archive.id) }
                    else { searchable.remove(archive.id) }
                    searchRevision += 1
                    continue
                }
            }
            searchable.insert(archive.id)
            completedIndexes.insert(archive.id)
            indexStorageBytes[archive.id] = index.storedBytes
            searchRevision += 1
            await finishUpdate(archive)
        }
    }

    private func finishUpdate(_ archive: InstalledArchive) async {
        guard let previousID = archive.replacesArchiveID,
              archives.contains(where: { $0.id == previousID }),
              !removing.contains(previousID), !removing.contains(archive.id),
              changingSearchMode != previousID, changingSearchMode != archive.id else { return }
        do {
            guard let removedID = try await library.finishUpdate(archive) else { return }
            inventoryRevision += 1
            archives.removeAll { $0.id == removedID }
            searchable.remove(removedID)
            searchRevision += 1
            completedIndexes.remove(removedID)
            searchModes[removedID] = nil
            indexStorageBytes[removedID] = nil
            errors[removedID] = nil
            errors[archive.id] = nil
        } catch {
            errors[archive.id] = "The earlier edition is still installed. \(error.localizedDescription)"
        }
    }
}
