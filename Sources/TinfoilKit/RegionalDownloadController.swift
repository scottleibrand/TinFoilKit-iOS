import Combine
import Foundation

@MainActor
final class RegionalDownloadController: ObservableObject {
    static let shared = RegionalDownloadController()

    enum Phase: Equatable {
        case idle, reviewing, downloading, installing, pausing, discarding

        var label: String {
            switch self {
            case .idle: "Ready"
            case .reviewing: "Checking manifest"
            case .downloading: "Preparing download"
            case .installing: "Verifying and installing"
            case .pausing: "Pausing"
            case .discarding: "Discarding download"
            }
        }
    }

    enum Source {
        case catalog(RegionalBundleCatalog.Entry)
        case publisher(RegionalBundleDownloadSource)
    }

    @Published private(set) var installed: [RegionalBundleStorage.Installed] = []
    @Published private(set) var pending: RegionalBundleDownload.Pending?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var fraction: Double?
    @Published private(set) var transferEstimate: DownloadTransferEstimate?
    @Published private(set) var isReady = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var invalidPending = false
    @Published private(set) var error: String?
    @Published private(set) var activityTitle: String?
    @Published private(set) var completedID: UUID?

    var isRunning: Bool { phase != .idle }
    var isPausing: Bool { phase == .pausing }
    var canPause: Bool { phase == .reviewing || phase == .downloading }

    private let storage: RegionalBundleStorage
    private let downloader: RegionalBundleDownload
    private let mapStorage: MapStorage
    private var operation: Task<Void, Never>?
    private var attempt: UUID?
    private var transferMeter = DownloadTransferMeter()
    private var measuredAsset: String?
    private var lastProgressAt: TimeInterval = 0
    private var estimatePublishedAt: TimeInterval = 0

    init(storage: RegionalBundleStorage = RegionalBundleStorage(),
         downloader: RegionalBundleDownload = .shared,
         mapStorage: MapStorage = MapStorage()) {
        self.storage = storage
        self.downloader = downloader
        self.mapStorage = mapStorage
    }

    deinit { operation?.cancel() }

    func refresh() async {
        guard !isRunning, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let failure = await Task { await self.reload() }.value
        if let failure { error = failure }
    }

    func isInstalled(_ entry: RegionalBundleCatalog.Entry) -> Bool {
        installed.contains { $0.isUsable && entry.matches($0.manifest) }
    }

    func review(_ source: Source, cellular: Bool) {
        guard isReady, pending == nil else { return }
        begin(.reviewing, title: title(for: source)) { controller, _ in
            controller.pending = try await controller.load(source, cellular: cellular)
        }
    }

    func start(_ entry: RegionalBundleCatalog.Entry) {
        guard isReady, pending == nil, !isInstalled(entry) else { return }
        begin(.reviewing, title: entry.region) { controller, id in
            controller.pending = try await controller.load(.catalog(entry), cellular: false)
            try Task.checkCancellation()
            try await controller.install(for: id)
        }
    }

    func repairEntry(for target: RegionalBundleStorage.Installed) -> RegionalBundleCatalog.Entry? {
        guard isReady, operation == nil, !isRefreshing, pending == nil,
              installed.contains(where: { $0.id == target.id && $0.manifest == target.manifest }) else { return nil }
        return RegionalBundleCatalog.entries.first { $0.matches(target.manifest) }
    }

    func repair(_ target: RegionalBundleStorage.Installed) {
        guard let entry = repairEntry(for: target) else { return }
        begin(.reviewing, title: entry.region) { controller, id in
            controller.pending = try await controller.downloader.loadRepair(entry, target: target)
            try Task.checkCancellation()
            try await controller.install(for: id)
        }
    }

    func resume() {
        guard isReady, let pending else { return }
        begin(.downloading, title: pending.manifest.region) { controller, id in
            try await controller.install(for: id)
        }
    }

    func discard() {
        guard pending != nil || invalidPending else { return }
        begin(.discarding, title: nil) { controller, _ in try await controller.downloader.discard() }
    }

    func pause() {
        guard let operation, canPause else { return }
        phase = .pausing
        transferEstimate = nil
        operation.cancel()
    }

    private func title(for source: Source) -> String {
        switch source {
        case .catalog(let entry): entry.region
        case .publisher: "Regional bundle"
        }
    }

    private func load(_ source: Source, cellular: Bool) async throws -> RegionalBundleDownload.Pending {
        switch source {
        case .catalog(let entry): try await downloader.load(entry, cellular: cellular)
        case .publisher(let link): try await downloader.load(link, cellular: cellular)
        }
    }

    private func install(for id: UUID) async throws {
        try Task.checkCancellation()
        let repairing = pending?.repairTargetID != nil
        phase = .downloading
        let bundle = try await downloader.install(in: storage) { [weak self] progress in
            let now = DownloadTransferMeter.now
            Task { @MainActor [weak self] in self?.report(progress, for: id, at: now) }
        }
        transferEstimate = nil
        let failure = repairing ? nil : await Self.selectBasemap(of: bundle, in: mapStorage)
        NotificationCenter.default.post(name: .offlineSetupRegionalBundleInstalled, object: repairing ? bundle.id : nil)
        completedID = bundle.id
        if let failure { error = failure }
    }

    private func begin(_ phase: Phase, title: String?,
                       action: @escaping @MainActor (RegionalDownloadController, UUID) async throws -> Void) {
        guard operation == nil, !isRefreshing else { return }
        let id = UUID()
        attempt = id
        self.phase = phase
        activityTitle = title
        completedID = nil
        error = nil
        fraction = nil
        transferEstimate = nil
        transferMeter = DownloadTransferMeter()
        measuredAsset = nil
        lastProgressAt = 0
        estimatePublishedAt = 0
        operation = Task { [weak self] in
            guard let self else { return }
            do { try await action(self, id) }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
            attempt = nil
            transferEstimate = nil
            // A pause cancels the transfer task. Read the saved manifest in a separate task.
            let failure = await Task { await self.reload() }.value
            if let failure, error == nil { error = failure }
            fraction = nil
            activityTitle = nil
            self.phase = .idle
            operation = nil
        }
    }

    private func report(_ next: RegionalBundleDownload.Progress, for id: UUID, at now: TimeInterval) {
        guard attempt == id, phase == .downloading else { return }
        switch next {
        case let .receiving(asset, received, total, network):
            guard total > 0, now >= lastProgressAt else { return }
            lastProgressAt = now
            let updatedFraction = max(fraction ?? 0, min(1, Double(received) / Double(total)))
            if fraction != updatedFraction { fraction = updatedFraction }

            let startsAsset = measuredAsset != asset
            if startsAsset {
                transferMeter = DownloadTransferMeter()
                measuredAsset = asset
            }
            if network { transferMeter.record(receivedBytes: received, totalBytes: total, at: now) }
            let measured = network ? transferMeter.estimate : nil
            let estimate = measured ?? DownloadTransferEstimate(
                receivedBytes: received, totalBytes: total, bytesPerSecond: nil, measuredAt: now
            )
            if transferEstimate == nil || startsAsset || now - estimatePublishedAt >= 1
                || estimate.receivedBytes < (transferEstimate?.receivedBytes ?? 0) {
                transferEstimate = estimate
                estimatePublishedAt = now
            }
        case .installing:
            phase = .installing
            fraction = nil
            transferEstimate = nil
        }
    }

    private func reload() async -> String? {
        do {
            pending = try await downloader.pending()
            invalidPending = false
            installed = try await storage.installedBundles()
            isReady = true
            return nil
        } catch {
            pending = nil
            invalidPending = true
            isReady = false
            return error.localizedDescription
        }
    }

    static func selectBasemap(of bundle: RegionalBundleStorage.Installed, in storage: MapStorage) async -> String? {
        guard bundle.manifest.assets.basemap != nil else { return nil }
        do {
            let id = OfflineMap.regionalID(bundle.id)
            guard try await storage.current()?.id != id else { return nil }
            _ = try await storage.selectMap(id)
            UserDefaults.standard.removeObject(forKey: "lastOfflineMapPosition")
            return nil
        } catch {
            return "\(bundle.manifest.region) is installed. To open its map, select it under Installed basemaps."
        }
    }
}

extension Notification.Name {
    static let offlineSetupRegionalBundleInstalled = Notification.Name("offlineSetupRegionalBundleInstalled")
}
