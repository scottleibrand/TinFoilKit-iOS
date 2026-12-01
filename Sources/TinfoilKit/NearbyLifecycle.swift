import SwiftUI
import UIKit

/// Keeps opt-in discovery alive across tabs and gives established public transfers time to finish.
@MainActor
final class NearbyLifecycle: ObservableObject {
    let discovery: NearbyDiscovery
    let notifications: NearbyResumeNotifications
    @Published private(set) var publicSyncEnabled: Bool

    private static let preferenceKey = "nearbyPublicSyncEnabled"
    private let defaults: UserDefaults
    private var phase: ScenePhase = .inactive
    private var nearbyScreens: Set<UUID> = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var assertionID: UUID?
    private var backgroundReceiveIDs: [String] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        publicSyncEnabled = defaults.bool(forKey: Self.preferenceKey)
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
            directory: archiveStage
        )
        if archiveTransfer == nil {
            Task { try? await NearbyArchiveFiles(directory: archiveStage).prune(keeping: []) }
        }
        discovery = NearbyDiscovery(publicReferences: NearbyPublicReference.catalogReferences + NearbyPublicWebCatalog.references,
                                    archiveTransfer: archiveTransfer)
        discovery.publicReferenceReceived = NearbyPublicWebCatalog.notifyIfWebReference
        notifications = NearbyResumeNotifications(defaults: defaults)
        discovery.activityDidChange = { [weak self] active in self?.transferActivityChanged(active) }
    }

    func updatePhase(_ phase: ScenePhase) {
        guard phase != self.phase else { return }
        self.phase = phase
        if phase == .background {
            backgroundReceiveIDs = publicSyncEnabled ? discovery.activePublicReceiveIDs : []
            if backgroundTask != .invalid, publicSyncEnabled, discovery.hasActivePublicTransfer {
                discovery.finishTransfersWithoutDiscovery()
            } else {
                notifyIfReceiveInterrupted()
                discovery.stop()
                endBackgroundTask()
            }
        } else {
            backgroundReceiveIDs = []
            if phase == .active { notifications.clear() }
            updateDiscovery()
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
            backgroundReceiveIDs = []
            notifications.clear()
            discovery.stop()
            endBackgroundTask()
        }
        updateDiscovery()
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
