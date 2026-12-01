import Combine
import Foundation

@MainActor
final class OfflineSetupRegion: ObservableObject {
    @Published private(set) var installed: [RegionalBundleStorage.Installed] = []
    @Published private(set) var pending: RegionalBundleDownload.Pending?
    @Published private(set) var progress: RegionalBundleDownload.Progress?
    @Published private(set) var isRunning = false
    @Published private(set) var isPausing = false
    @Published private(set) var isReady = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var error: String?

    private let storage: RegionalBundleStorage
    private let downloader: RegionalBundleDownload
    private let mapStorage: MapStorage
    private var operation: Task<Void, Never>?
    private var attempt: UUID?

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
        error = await reload()
    }

    func isInstalled(_ entry: RegionalBundleCatalog.Entry) -> Bool {
        installed.contains { $0.isUsable && entry.matches($0.manifest) }
    }

    func start(_ entry: RegionalBundleCatalog.Entry) {
        guard pending == nil, !isInstalled(entry) else { return }
        download(entry)
    }

    func resume() {
        guard pending != nil else { return }
        download(nil)
    }

    func pause() {
        guard let operation, !isPausing else { return }
        isPausing = true
        operation.cancel()
    }

    private func download(_ entry: RegionalBundleCatalog.Entry?) {
        guard isReady, !isRefreshing, !isRunning else { return }
        let id = UUID()
        attempt = id
        progress = nil
        error = nil
        isRunning = true
        operation = Task { [weak self, downloader, storage, mapStorage] in
            var failure: String?
            do {
                try Task.checkCancellation()
                if let entry {
                    let manifest = try await downloader.load(entry, cellular: false)
                    self?.pending = manifest
                }
                try Task.checkCancellation()
                let bundle = try await downloader.install(in: storage) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.report(progress, for: id) }
                }
                failure = await Self.selectBasemap(of: bundle, in: mapStorage)
                NotificationCenter.default.post(name: .offlineSetupRegionalBundleInstalled, object: nil)
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            await self?.finish(failure)
        }
    }

    private func report(_ next: RegionalBundleDownload.Progress, for id: UUID) {
        guard attempt == id, !isPausing else { return }
        if case let .receiving(_, received, _) = next {
            switch progress {
            case .installing: return
            case .receiving(_, let previous, _) where received < previous: return
            default: break
            }
        }
        progress = next
    }

    private func finish(_ failure: String?) async {
        attempt = nil
        progress = nil
        let stateFailure = await reload()
        error = failure ?? stateFailure
        isPausing = false
        isRunning = false
        operation = nil
    }

    private func reload() async -> String? {
        do {
            installed = try await storage.installedBundles()
            pending = try await downloader.pending()
            isReady = true
            return nil
        } catch {
            pending = nil
            isReady = false
            return error.localizedDescription
        }
    }

    private static func selectBasemap(of bundle: RegionalBundleStorage.Installed, in storage: MapStorage) async -> String? {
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
