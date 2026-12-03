import Combine
import Foundation

@MainActor
final class NWPSRiverStore: ObservableObject {
    struct Client: Sendable {
        let gauges: @Sendable (Double, Double, Bool) async throws -> [NWPSRiverFeed.Gauge]
        let readings: @Sendable (NWPSRiverFeed.Gauge, Bool) async throws -> NWPSRiverFeed.Snapshot

        static let live = Self(
            gauges: { try await NWPSRiverFeed.gauges(latitude: $0, longitude: $1, allowMetered: $2) },
            readings: { try await NWPSRiverFeed.readings(for: $0, allowMetered: $1) }
        )
    }

    @Published private(set) var gauges: [NWPSRiverFeed.Gauge] = []
    @Published private(set) var hasSearchedGauges = false
    @Published private(set) var selectedGauge: NWPSRiverFeed.Gauge?
    @Published private(set) var snapshot: NWPSRiverFeed.Snapshot?
    @Published private(set) var isFinding = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage: String?

    private struct Entry: Codable {
        let gauge: NWPSRiverFeed.Gauge
        let snapshot: NWPSRiverFeed.Snapshot?
    }

    private struct SearchArea: Equatable {
        let latitude: Double
        let longitude: Double
    }

    private static let cacheLimit = 131_072
    private let directory: URL
    private let file: URL
    private let client: Client
    private var connection: RegionalUpdateConnection?
    private var allowMetered = false
    private var searchArea: SearchArea?
    private var lookup: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var lookupID = UUID()
    private var refreshID = UUID()
    private var throttle = RegionalRefreshThrottle()

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("RiverGauge"),
         client: Client = .live) {
        self.client = client
        self.directory = directory
        file = directory.appendingPathComponent("selection.json")
        if let entry = Self.read(file), entry.gauge.isValid {
            selectedGauge = entry.gauge
            if let saved = entry.snapshot, saved.gauge == entry.gauge,
               saved.checkedAt.timeIntervalSinceReferenceDate.isFinite {
                snapshot = saved
            }
        }
    }

    func setConnection(_ connection: RegionalUpdateConnection?, allowMetered: Bool) {
        guard self.connection != connection || self.allowMetered != allowMetered else { return }
        self.connection = connection
        self.allowMetered = allowMetered
        cancelLookup()
        cancelRefresh()
    }

    func findGauges(near home: HouseholdPlace) async {
        guard !Task.isCancelled, home.isValid else { return }
        let requested = SearchArea(latitude: (home.latitude * 100).rounded() / 100,
                                   longitude: (home.longitude * 100).rounded() / 100)
        if searchArea != requested {
            cancelLookup()
            searchArea = requested
            gauges = []
            hasSearchedGauges = false
        }
        if let lookup {
            await lookup.value
            return
        }
        guard mayRefresh else {
            errorMessage = "Connect to an allowed network to find river gauges."
            return
        }
        cancelRefresh()
        errorMessage = nil
        isFinding = true
        let id = UUID()
        lookupID = id
        let client = client
        let allowMetered = allowMetered
        let task = Task { [weak self] in
            defer { self?.finishLookup(id) }
            do {
                let found = try await client.gauges(requested.latitude, requested.longitude, allowMetered)
                try Task.checkCancellation()
                guard let self, lookupID == id else { return }
                gauges = found
                hasSearchedGauges = true
            } catch {
                guard let self, lookupID == id, !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
        lookup = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func select(_ gauge: NWPSRiverFeed.Gauge) {
        guard gauge.isValid, selectedGauge?.id != gauge.id else { return }
        cancelLookup()
        cancelRefresh()
        do {
            try write(Entry(gauge: gauge, snapshot: nil))
            selectedGauge = gauge
            snapshot = nil
            errorMessage = nil
            throttle = RegionalRefreshThrottle()
        } catch {
            errorMessage = "The river gauge selection could not be saved."
        }
    }

    func clearSelection() {
        cancelLookup()
        cancelRefresh()
        do {
            do { try FileManager.default.removeItem(at: file) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
            selectedGauge = nil
            snapshot = nil
            gauges = []
            hasSearchedGauges = false
            searchArea = nil
            errorMessage = nil
            throttle = RegionalRefreshThrottle()
        } catch {
            errorMessage = "The saved river gauge could not be removed."
        }
    }

    func refresh(force: Bool = false) async {
        guard !Task.isCancelled, let gauge = selectedGauge, !isFinding else { return }
        guard mayRefresh else {
            if force { errorMessage = "Connect to an allowed network to check the river gauge." }
            return
        }
        if let refreshTask {
            await refreshTask.value
            return
        }
        guard force || snapshot.map({ Date.now.timeIntervalSince($0.checkedAt) >= 3_600 }) != false,
              throttle.begin(after: .seconds(60)) else { return }
        isRefreshing = true
        errorMessage = nil
        let id = UUID()
        refreshID = id
        let client = client
        let allowMetered = allowMetered
        let task = Task { [weak self] in
            defer { self?.finishRefresh(id) }
            do {
                let next = try await client.readings(gauge, allowMetered)
                try Task.checkCancellation()
                guard let self, refreshID == id else { return }
                guard next.gauge == gauge, next.checkedAt.timeIntervalSinceReferenceDate.isFinite else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try write(Entry(gauge: gauge, snapshot: next))
                snapshot = next
                throttle.finishSuccessfully()
            } catch {
                guard let self, refreshID == id, !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
        refreshTask = task
        await task.value
    }

    private var mayRefresh: Bool { connection?.allowsRefresh(allowMetered: allowMetered) == true }

    private func finishLookup(_ id: UUID) {
        guard lookupID == id else { return }
        lookup = nil
        isFinding = false
    }

    private func finishRefresh(_ id: UUID) {
        guard refreshID == id else { return }
        refreshTask = nil
        isRefreshing = false
    }

    private func cancelLookup() {
        lookup?.cancel()
        finishLookup(lookupID)
        lookupID = UUID()
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        finishRefresh(refreshID)
        refreshID = UUID()
        throttle.connectionInterrupted()
    }

    private static func read(_ file: URL) -> Entry? {
        guard let input = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? input.close() }
        guard let data = try? input.read(upToCount: cacheLimit + 1),
              data.count <= cacheLimit else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    private func write(_ entry: Entry) throws {
        let data = try JSONEncoder().encode(entry)
        guard data.count <= Self.cacheLimit else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        var folder = directory
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try folder.setResourceValues(settings)
        #endif
        try data.write(to: file, options: .atomic)
    }
}
