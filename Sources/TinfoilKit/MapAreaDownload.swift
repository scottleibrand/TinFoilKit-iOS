import Combine
import Foundation

@MainActor
final class MapAreaDownload: ObservableObject {
    enum Status: Equatable {
        case saving(completed: Int)
        case paused
        case incomplete
        case saved
    }

    @Published private(set) var selection: MapAreaSelection?
    @Published private(set) var status: Status?
    @Published private(set) var revision = 0

    private static let selectionKey = "pendingOfflineMapArea"
    private let defaults: UserDefaults
    private let saveTile: @Sendable (MapTile, PMTileArchive) async -> ExploredMapTiles.Outcome
    private var task: Task<Void, Never>?
    private var attempt: UUID?
    private var source: PMTileArchive?

    init(defaults: UserDefaults = .standard,
         saveTile: @escaping @Sendable (MapTile, PMTileArchive) async -> ExploredMapTiles.Outcome = { tile, source in
             await ExploredMapTiles.shared.save(tile, seed: nil, download: true, archiveOverride: source)
         }) {
        self.defaults = defaults
        self.saveTile = saveTile
        if let data = defaults.data(forKey: Self.selectionKey),
           let selection = try? JSONDecoder().decode(MapAreaSelection.self, from: data) {
            self.selection = selection
            self.status = .paused
        }
    }

    static func forApp() -> MapAreaDownload {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["TFK_TEST_MAP_AREA_DOWNLOAD"] == "1",
           let defaults = UserDefaults(suiteName: "org.tinfoilkit.MapAreaDownloadFixture") {
            return MapAreaDownload(defaults: defaults) { _, _ in
                do {
                    try await Task.sleep(for: .seconds(4))
                    return .saved
                } catch {
                    return .missing
                }
            }
        }
        #endif
        return MapAreaDownload()
    }

    deinit {
        task?.cancel()
    }

    func start(_ selection: MapAreaSelection) {
        guard self.selection == nil, let encoded = try? JSONEncoder().encode(selection) else { return }
        defaults.set(encoded, forKey: Self.selectionKey)
        self.selection = selection
        resume()
    }

    func resume() {
        guard attempt == nil, let selection else { return }
        let id = UUID()
        let source = ExploredMapTiles.areaDownloadSource()
        self.source = source
        let tiles = selection.tiles
        attempt = id
        status = .saving(completed: 0)
        task = Task { [weak self, saveTile] in
            var completed = 0
            var savedSinceRefresh = false
            var nextRefresh = ContinuousClock.now
            for start in stride(from: 0, to: tiles.count, by: 4) {
                guard !Task.isCancelled else { return }
                let batch = tiles[start..<min(start + 4, tiles.count)]
                let outcomes = await withTaskGroup(of: ExploredMapTiles.Outcome.self, returning: [ExploredMapTiles.Outcome].self) { group in
                    for tile in batch {
                        group.addTask { await saveTile(tile, source) }
                    }
                    var outcomes: [ExploredMapTiles.Outcome] = []
                    for await outcome in group { outcomes.append(outcome) }
                    return outcomes
                }
                guard !Task.isCancelled, self?.attempt == id else { return }
                completed += outcomes.filter { $0 != .missing }.count
                savedSinceRefresh = savedSinceRefresh || outcomes.contains(.saved)
                if ContinuousClock.now >= nextRefresh {
                    if savedSinceRefresh { self?.revision += 1 }
                    savedSinceRefresh = false
                    self?.status = .saving(completed: completed)
                    nextRefresh = ContinuousClock.now + .milliseconds(200)
                }
                if outcomes.allSatisfy({ $0 == .missing }) { break }
            }
            guard let self, self.attempt == id, !Task.isCancelled else { return }
            if savedSinceRefresh { self.revision += 1 }
            self.attempt = nil
            self.task = nil
            self.source = nil
            if !tiles.isEmpty, completed == tiles.count {
                self.defaults.removeObject(forKey: Self.selectionKey)
                self.selection = nil
                self.status = .saved
            } else {
                self.status = .incomplete
            }
        }
    }

    func pause() {
        guard attempt != nil else { return }
        attempt = nil
        task?.cancel()
        task = nil
        if let source { Task { await source.cancelPendingReads() } }
        source = nil
        revision += 1
        status = .paused
    }

    func discard() {
        pause()
        defaults.removeObject(forKey: Self.selectionKey)
        selection = nil
        status = nil
    }
}
