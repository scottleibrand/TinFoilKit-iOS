import SwiftUI

struct OfflineModelDownloadView: View {
    @ObservedObject private var store: OfflineModelStore
    private let removalDisabled: Bool
    @AppStorage("offlineModelAllowsCellular") private var cellular = false
    @AppStorage(LibraryAnswer.preferDownloadedModelKey) private var preferGemma = false
    @State private var confirmingRemoval = false

    @MainActor
    init(store: OfflineModelStore? = nil, removalDisabled: Bool = false) {
        self.store = store ?? .shared
        self.removalDisabled = removalDisabled
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Model", value: store.artifact.name)
                    .accessibilityIdentifier("offline-model-name")
                LabeledContent("Size", value: store.artifact.download.byteCount.formatted(.byteCount(style: .file)))
                controls
            } footer: {
                Text("Answers run on your device after installation. Keep Tinfoil Kit open while downloading. You can resume an interrupted download.")
            }
            if store.installedURL == nil {
                Section("Download settings") {
                    Toggle("Allow cellular data", isOn: $cellular)
                        .disabled(downloading)
                }
            } else if LibraryAnswer.appleModelAvailable {
                Section("Ask and Offline Chat") {
                    Toggle("Prefer Gemma for Ask and Offline Chat", isOn: $preferGemma)
                }
            }
            Section {
                Link("Model card and license", destination: store.artifact.modelCard)
            }
        }
        .navigationTitle("Offline model")
        .confirmationDialog("Remove the offline model?", isPresented: $confirmingRemoval) {
            Button("Remove model", role: .destructive) { store.remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can download it again from this screen.")
        }
    }

    private var downloading: Bool {
        switch store.status {
        case .downloading, .pausing, .verifying: true
        default: false
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch store.status {
        case .available:
            Button("Download model") { store.download(cellular: cellular) }
        case .downloading(let bytes):
            ProgressView(value: Double(bytes), total: Double(store.artifact.download.byteCount)) {
                Text("Downloading")
            }
            if let estimate = store.transferEstimate { DownloadTransferDetails(estimate: estimate) }
            Button("Pause download") { store.pause() }
        case .pausing:
            ProgressView("Pausing")
        case .paused:
            Button("Resume download") { store.download(cellular: cellular) }
            discard
        case .verifying:
            ProgressView("Verifying model")
        case .installed:
            installedControls
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
            if store.installedURL != nil {
                installedControls
            } else {
                Button("Retry download") { store.download(cellular: cellular) }
                if store.hasPartialDownload { discard }
            }
        }
    }

    private var discard: some View {
        Button("Discard partial download", role: .destructive) { store.discardPartialDownload() }
    }

    private var installedControls: some View {
        Group {
            Label("Available offline", systemImage: "checkmark.circle")
            Button("Remove model", role: .destructive) { confirmingRemoval = true }
                .disabled(removalDisabled)
        }
    }
}
