import BackgroundTasks
import SwiftUI
import UIKit

/// Keeps opt-in discovery alive across tabs and gives established public transfers time to finish.
@MainActor
final class NearbyLifecycle: ObservableObject {
    static let shared = NearbyLifecycle()
    static let refreshIdentifier = "org.tinfoilkit.ios.nearby-refresh"

    enum StorageReserve: Int, CaseIterable, Identifiable {
        case automatic = 0, oneGB = 1, fiveGB = 5, tenGB = 10

        var id: Self { self }
        var bytes: Int64 { Int64(rawValue) * 1_000_000_000 }
    }

    let discovery: NearbyDiscovery
    let notifications: NearbyResumeNotifications
    @Published private(set) var publicSyncEnabled: Bool
    @Published private(set) var storageReserve: StorageReserve

    private static let preferenceKey = "nearbyPublicSyncEnabled"
    private static let storageReserveKey = "nearbyPublicStorageReserveGB"
    private let defaults: UserDefaults
    private var phase: ScenePhase = .inactive
    private var nearbyScreens: Set<UUID> = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var assertionID: UUID?
    private var backgroundReceiveIDs: [String] = []
    private var refreshRegistered = false
    private var checkingRefreshRequests = false
    private var refreshTask: BGAppRefreshTask?
    private var refreshDeadline: Task<Void, Never>?
    private var refreshReceiveIDs: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        publicSyncEnabled = defaults.bool(forKey: Self.preferenceKey)
        storageReserve = Self.readStorageReserve(defaults)
        let catalog = NearbyArchiveCatalog(downloads: .shared)
        let basemaps = NearbyBasemapCatalog()
        let regional = NearbyRegionalCatalog()
        let archiveStage = URL.applicationSupportDirectory.appendingPathComponent("NearbyArchives", isDirectory: true)
        let pins = catalog.pins + basemaps.pins + regional.pins
        let archiveTransfer = pins.isEmpty ? nil : NearbyArchiveTransfer(
            catalog: .init(pins: pins, needs: { pin in
                if let asset = NearbyRegionalCatalog.asset(for: pin) { return await regional.needs(asset) }
                if NearbyBasemapCatalog.edition(for: pin) != nil { return await basemaps.needs(pin) }
                return await catalog.needs(pin)
            }, source: { pin in
                if NearbyBasemapCatalog.edition(for: pin) != nil { return await basemaps.source(pin) }
                return await catalog.source(pin)
            }, install: { pin, file in
                if let asset = NearbyRegionalCatalog.asset(for: pin) {
                    try await regional.install(asset, from: file)
                } else if NearbyBasemapCatalog.edition(for: pin) != nil {
                    try await basemaps.install(pin, file)
                } else {
                    try await catalog.install(pin, file)
                }
            }, preparedReader: { pin, offset in
                guard let asset = NearbyRegionalCatalog.asset(for: pin) else { return nil }
                return await regional.reader(asset, offset: offset)
            }, reservesIndexSpace: { pin in
                if let asset = NearbyRegionalCatalog.asset(for: pin) { return asset.kind == .routing }
                return NearbyBasemapCatalog.edition(for: pin) == nil
            }),
            directory: archiveStage,
            freeSpaceReserve: { Self.readStorageReserve(defaults).bytes }
        )
        if archiveTransfer == nil {
            Task { try? await NearbyArchiveFiles(directory: archiveStage).prune(keeping: []) }
        }
        discovery = NearbyDiscovery(publicReferences: NearbyPublicReference.catalogReferences + NearbyPublicWebCatalog.references,
                                    archiveTransfer: archiveTransfer)
        discovery.publicReferenceReceived = NearbyPublicWebCatalog.notifyIfWebReference
        notifications = NearbyResumeNotifications(defaults: defaults)
        discovery.activityDidChange = { [weak self] active in self?.transferActivityChanged(active) }
        discovery.archiveReceiveDidStart = { [weak self] id in
            guard let self, self.refreshTask != nil else { return }
            self.refreshReceiveIDs.insert(id)
        }
    }

    func registerRefresh() {
        refreshRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshIdentifier, using: .main) {
            [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let refresh = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.runRefresh(refresh)
            }
        }
    }

    func updatePhase(_ phase: ScenePhase) {
        guard phase != self.phase else { return }
        self.phase = phase
        if phase == .background {
            scheduleRefresh()
            guard refreshTask == nil else { return }
            backgroundReceiveIDs = publicSyncEnabled ? discovery.activePublicReceiveIDs : []
            if backgroundTask != .invalid, publicSyncEnabled, discovery.hasActivePublicTransfer {
                discovery.finishTransfersWithoutDiscovery()
            } else {
                notifyIfReceiveInterrupted()
                discovery.stop()
                endBackgroundTask()
            }
        } else if phase == .active {
            if let refreshTask { finishRefresh(refreshTask, success: true, foreground: true) }
            backgroundReceiveIDs = []
            notifications.clear()
            updateDiscovery()
            if publicSyncEnabled, discovery.hasActivePublicTransfer { beginBackgroundTask() }
        }
    }

    func setNearbyScreen(_ id: UUID, visible: Bool) {
        if visible { nearbyScreens.insert(id) }
        else { nearbyScreens.remove(id) }
        updateDiscovery()
    }

    func setPublicSyncEnabled(_ enabled: Bool) {
        guard enabled != publicSyncEnabled else { return }
        publicSyncEnabled = enabled
        defaults.set(enabled, forKey: Self.preferenceKey)
        if !enabled {
            if refreshRegistered {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshIdentifier)
            }
            if let refreshTask { finishRefresh(refreshTask, success: true) }
            backgroundReceiveIDs = []
            notifications.clear()
            discovery.stop()
            endBackgroundTask()
        }
        updateDiscovery()
    }

    private func scheduleRefresh() {
        guard refreshRegistered, publicSyncEnabled, !checkingRefreshRequests else { return }
        checkingRefreshRequests = true
        let identifier = Self.refreshIdentifier
        BGTaskScheduler.shared.getPendingTaskRequests { [weak self] requests in
            let pending = requests.contains { $0.identifier == identifier }
            Task { @MainActor in
                guard let self else { return }
                self.checkingRefreshRequests = false
                guard self.publicSyncEnabled, !pending else { return }
                let request = BGAppRefreshTaskRequest(identifier: identifier)
                request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
                try? BGTaskScheduler.shared.submit(request)
            }
        }
    }

    private func runRefresh(_ task: BGAppRefreshTask) {
        guard publicSyncEnabled, refreshTask == nil, backgroundTask == .invalid,
              UIApplication.shared.applicationState == .background else {
            scheduleRefresh()
            task.setTaskCompleted(success: true)
            return
        }
        refreshTask = task
        refreshReceiveIDs.removeAll()
        task.expirationHandler = { [weak self, weak task] in
            Task { @MainActor in
                guard let task else { return }
                self?.finishRefresh(task, success: false)
            }
        }
        // Finish before the usual app-refresh allowance, or sooner if iOS expires it.
        refreshDeadline = Task { [weak self, weak task] in
            do { try await Task.sleep(for: .seconds(20)) }
            catch { return }
            guard let task else { return }
            self?.finishRefresh(task, success: true)
        }
        discovery.start(publicSync: true)
    }

    private func finishRefresh(_ task: BGAppRefreshTask, success: Bool, foreground: Bool = false) {
        guard refreshTask === task else { return }
        refreshTask = nil
        refreshDeadline?.cancel()
        refreshDeadline = nil
        if !foreground {
            if publicSyncEnabled, refreshReceiveIDs.contains(where: { !discovery.receivedPublicItem($0) }) {
                notifications.notifyInterruptedReceive()
            }
            discovery.stop()
        }
        refreshReceiveIDs.removeAll()
        scheduleRefresh()
        task.setTaskCompleted(success: success)
    }

    func setStorageReserve(_ reserve: StorageReserve) {
        guard reserve != storageReserve else { return }
        defaults.set(reserve.rawValue, forKey: Self.storageReserveKey)
        storageReserve = reserve
    }

    private static func readStorageReserve(_ defaults: UserDefaults) -> StorageReserve {
        StorageReserve(rawValue: defaults.integer(forKey: storageReserveKey)) ?? .automatic
    }

    private func updateDiscovery() {
        guard phase != .background else { return }
        let shouldDiscover = publicSyncEnabled || !nearbyScreens.isEmpty
        if !shouldDiscover {
            discovery.stop()
        } else if phase == .active {
            discovery.start(publicSync: publicSyncEnabled)
        }
    }

    private func transferActivityChanged(_ active: Bool) {
        guard refreshTask == nil else { return }
        if active {
            if publicSyncEnabled, phase != .background { beginBackgroundTask() }
        } else {
            if phase == .background { notifyIfReceiveInterrupted() }
            endBackgroundTask()
            if phase == .background { discovery.stop() }
        }
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        let id = UUID()
        assertionID = id
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish Nearby public transfer") { [weak self] in
            guard let self, self.assertionID == id else { return }
            if self.phase == .background { self.notifyIfReceiveInterrupted() }
            self.discovery.stop()
            self.endBackgroundTask()
            self.updateDiscovery()
        }
        if backgroundTask == .invalid { assertionID = nil }
    }

    private func notifyIfReceiveInterrupted() {
        let interrupted = backgroundReceiveIDs.contains { !discovery.receivedPublicItem($0) }
        backgroundReceiveIDs = []
        if publicSyncEnabled, interrupted {
            notifications.notifyInterruptedReceive()
        }
    }

    private func endBackgroundTask() {
        assertionID = nil
        guard backgroundTask != .invalid else { return }
        let ending = backgroundTask
        backgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(ending)
    }
}
