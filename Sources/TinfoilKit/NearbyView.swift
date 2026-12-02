import SwiftUI
import UIKit

struct NearbyView: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var nearby: NearbyLifecycle
    @EnvironmentObject private var discovery: NearbyDiscovery
    @EnvironmentObject private var notifications: NearbyResumeNotifications
    @State private var screenID = UUID()

    var body: some View {
        List {
            Section {
                if let id = discovery.localID {
                    LabeledContent("Your nearby code") {
                        Text(Self.code(for: id)).font(.body.monospaced())
                    }
                }
                discoveryStatus
            } footer: {
                Text("Match the code shown on the other device to its entry below.")
            }

            if !discovery.peers.isEmpty {
                Section("Nearby devices") {
                    ForEach(discovery.peers, id: \.id) { peer in
                        Label {
                            Text(Self.code(for: peer.id)).font(.body.monospaced())
                        } icon: {
                            Image(systemName: "iphone")
                        }
                    }
                }
            }
            Section {
                Toggle("Sync public content", isOn: Binding(
                    get: { nearby.publicSyncEnabled },
                    set: { nearby.setPublicSyncEnabled($0) }
                ))
                if nearby.publicSyncEnabled {
                    Picker("Keep free on this iPhone", selection: Binding(
                        get: { nearby.storageReserve },
                        set: { nearby.setStorageReserve($0) }
                    )) {
                        ForEach(NearbyLifecycle.StorageReserve.allCases) { reserve in
                            if reserve == .automatic {
                                Text("Automatic").tag(reserve)
                            } else {
                                Text(reserve.bytes.formatted(.byteCount(style: .decimal))).tag(reserve)
                            }
                        }
                    }
                    Text("Nearby checks this reserve before starting or resuming a book or regional download.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let progress = discovery.publicFileReceive {
                        let title = NearbyBasemapCatalog.edition(for: progress.pin)?.title
                            ?? NearbyRegionalCatalog.asset(for: progress.pin)?.title
                            ?? PackCatalog.entries.first { $0.pack.editionKey == progress.pin.id }?.pack.title
                            ?? "Offline reference"
                        if progress.isVerifying {
                            ProgressView("Verifying \(title)")
                        } else {
                            ProgressView("Receiving \(title)", value: Double(progress.bytes),
                                         total: Double(progress.pin.byteCount))
                        }
                    }
                    Toggle("Notify me about interrupted downloads", isOn: Binding(
                        get: { notifications.isEnabled },
                        set: { enabled in Task { await notifications.setEnabled(enabled) } }
                    ))
                    if notifications.authorizationUnavailable {
                        Button("Open notification settings") {
                            if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                                openURL(settings)
                            }
                        }
                    }
                }
                ForEach(discovery.publicReferences) { reference in
                    NavigationLink(reference.title) {
                        ScrollView {
                            Text(reference.text)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        .navigationTitle(reference.title)
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
            } footer: {
                Text("Nearby syncs verified public content. Received books appear in Library, regional data in Map, and web references in Ask. iOS may briefly check for peers in the background when public sync is enabled.")
            }
            Section("Private sharing") {
                NavigationLink {
                    NearbyPrivateSendView()
                } label: {
                    Label("Offer an imported archive", systemImage: "arrow.up.circle")
                }
                NavigationLink {
                    NearbyPrivateReceiveView()
                } label: {
                    Label("Receive a private archive", systemImage: "arrow.down.circle")
                }
                NavigationLink {
                    NearbyPrivateReceiveView(version: .savedText)
                } label: {
                    Label("Receive saved Ask content", systemImage: "doc.badge.arrow.down")
                }
                NavigationLink {
                    NearbyPrivateReceiveView(version: .onlineAnswer)
                } label: {
                    Label("Receive an online answer", systemImage: "text.bubble")
                }
            }
        }
        .navigationTitle("Nearby")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { nearby.setNearbyScreen(screenID, visible: true) }
        .onDisappear { nearby.setNearbyScreen(screenID, visible: false) }
    }

    @ViewBuilder
    private var discoveryStatus: some View {
        switch discovery.state {
        case .idle, .starting:
            ProgressView("Starting nearby discovery")
        case .discovering:
            Label(discovery.peers.isEmpty ? "Looking for nearby devices" : "Nearby discovery is active",
                  systemImage: "dot.radiowaves.left.and.right")
        case let .waiting(message):
            Label(message, systemImage: "wifi.exclamationmark")
            Button("Retry") { discovery.rotate() }
        case .permissionDenied:
            Label("Allow local network access to find nearby devices.", systemImage: "wifi.exclamationmark")
            Button("Open Settings") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            Button("Retry") { discovery.rotate() }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle")
            Button("Retry") { discovery.rotate() }
        }
    }

    private static func code(for id: String) -> String {
        let code = id.prefix(8).uppercased()
        return String(code.prefix(4)) + "-" + String(code.suffix(4))
    }
}
