import SwiftUI

struct OfflineSetupView: View {
    @ObservedObject var packs: PackDownloads
    @ObservedObject private var model = OfflineModelStore.shared
    @StateObject private var region = OfflineSetupRegion()
    @Environment(\.dismiss) private var dismiss
    @State private var includeBooks = true
    @State private var includeModel = false
    @State private var language: PackCatalog.Language?
    @State private var regionID: String?
    @State private var availableBytes: Int64?
    @State private var libraryError: String?

    private let regions = RegionalBundleCatalog.entries

    private var booksBytes: Int64 {
        packs.restoring ? 0 : packs.sizeEstimate(for: .essentials, language: language)
    }

    private var selectedRegion: RegionalBundleCatalog.Entry? {
        regions.first { $0.id == regionID }
    }

    private var modelBytes: Int64 {
        guard DownloadedLanguageModel.isSupported, model.installedURL == nil else { return 0 }
        switch model.status {
        case .available, .paused, .failed: return model.artifact.download.byteCount
        case .downloading, .pausing, .verifying, .installed: return 0
        }
    }

    private var regionBytes: Int64 {
        guard region.isReady, !region.isRefreshing, !region.isRunning, region.pending == nil,
              let selectedRegion, !region.isInstalled(selectedRegion) else { return 0 }
        return selectedRegion.byteCount
    }

    private var totalBytes: Int64 {
        (includeBooks ? booksBytes : 0) + regionBytes + (includeModel ? modelBytes : 0)
    }

    private var fits: Bool { availableBytes.map { totalBytes <= $0 } ?? true }

    var body: some View {
        NavigationStack {
            Form {
                Section("Use Files") {
                    NavigationLink {
                        PortableLibraryView(downloads: packs)
                    } label: {
                        Label("Install offline kit from Files", systemImage: "folder")
                    }
                    NavigationLink {
                        PortableKitExportView()
                    } label: {
                        Label("Export offline kit to Files", systemImage: "square.and.arrow.up")
                    }
                }
                .disabled(region.isRunning)
                libraryChoices
                regionChoices
                if DownloadedLanguageModel.isSupported { modelChoices }
            }
            .navigationTitle("Offline setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(region.isRunning)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actions
            }
        }
        .interactiveDismissDisabled(region.isRunning)
        .task {
            updateCapacity()
            await region.refresh()
        }
        .onDisappear { region.pause() }
    }

    private var libraryChoices: some View {
        Section("Library") {
            Toggle("Essentials books", isOn: $includeBooks)
                .accessibilityIdentifier("setup-books")
                .disabled(packs.restoring || region.isRunning)
            if includeBooks {
                Picker("Language", selection: $language) {
                    Text("All languages").tag(nil as PackCatalog.Language?)
                    ForEach(PackCatalog.Language.allCases, id: \.self) { language in
                        Text(language.title).tag(Optional(language))
                    }
                }
                .disabled(region.isRunning)
                if packs.restoring {
                    ProgressView("Checking library")
                } else if let error = PackCatalog.loadError {
                    Text(error).foregroundStyle(.secondary)
                } else if booksBytes == 0 {
                    Text("No additional downloads to start for this selection.")
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Download size", value: formatted(booksBytes))
                }
            }
            if let libraryError {
                Text(libraryError).foregroundStyle(.secondary)
            }
        }
    }

    private var regionChoices: some View {
        Section {
            if let pending = region.pending {
                LabeledContent("Region", value: pending.manifest.region)
                LabeledContent("Network", value: pending.cellular ? "Wi-Fi and cellular" : "Wi-Fi only")
                if !region.isRunning {
                    Button("Resume regional download") {
                        if let entry = regions.first(where: { $0.matches(pending.manifest) }) { regionID = entry.id }
                        region.resume()
                    }
                    .accessibilityIdentifier("setup-resume-region")
                }
            } else {
                Picker("Regional map", selection: $regionID) {
                    Text("No region").tag(nil as String?)
                    ForEach(regions) { entry in
                        Text(entry.region).tag(Optional(entry.id))
                    }
                }
                .accessibilityIdentifier("setup-region")
                .disabled(!region.isReady || region.isRefreshing || region.isRunning)
                if let selectedRegion {
                    if region.isInstalled(selectedRegion) {
                        Label("Installed", systemImage: "checkmark.circle")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Regional bundle installed")
                            .accessibilityIdentifier("setup-region-status")
                    } else if !region.isRunning {
                        LabeledContent("Download size", value: formatted(selectedRegion.byteCount))
                    }
                }
            }
            if region.isRunning {
                regionProgress
                Button(region.isPausing ? "Pausing…" : "Pause regional download") { region.pause() }
                    .disabled(region.isPausing || isInstallingRegion)
            } else if region.isRefreshing || (!region.isReady && region.error == nil) {
                ProgressView("Checking regional downloads")
            } else if !region.isReady {
                Button("Check regional downloads again") { Task { await region.refresh() } }
            }
            if let error = region.error {
                Text(error).foregroundStyle(.secondary)
            }
        } header: {
            Text("Map")
        } footer: {
            Text("A regional bundle includes a basemap, address and service search, and walking and driving directions.")
        }
    }

    private var isInstallingRegion: Bool {
        if case .installing = region.progress { return true }
        return false
    }

    @ViewBuilder
    private var regionProgress: some View {
        switch region.progress {
        case .receiving(_, let received, let total):
            ProgressView(value: Double(received), total: Double(total)) { Text("Downloading regional bundle") }
        case .installing: ProgressView("Verifying and installing regional bundle")
        case nil: ProgressView("Preparing regional download")
        }
    }

    private var modelChoices: some View {
        Section("On-device AI") {
            if modelBytes > 0 {
                Toggle(model.artifact.name, isOn: $includeModel)
                    .accessibilityIdentifier("setup-model")
                    .disabled(region.isRunning)
                if includeModel {
                    LabeledContent("Download size", value: formatted(modelBytes))
                    Link("Model card and license", destination: model.artifact.modelCard)
                }
            } else if model.installedURL != nil {
                LabeledContent(model.artifact.name, value: "Installed")
            } else {
                LabeledContent(model.artifact.name, value: "Download in progress")
            }
            if case let .failed(message) = model.status, model.installedURL == nil {
                Text(message).foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Download size", value: formatted(totalBytes))
                .accessibilityIdentifier("setup-download-size")
            if fits {
                Text("New downloads use Wi-Fi. Installation and indexing require additional storage.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Free up storage or choose fewer downloads.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(action: start) {
                Text("Start downloads").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("setup-start")
            .disabled(totalBytes == 0 || !fits || region.isRunning)
        }
        .padding()
        .background(.regularMaterial)
    }

    private func start() {
        updateCapacity()
        guard totalBytes > 0, fits, !region.isRunning else { return }
        if includeBooks, booksBytes > 0 {
            packs.start(.essentials, language: language)
            libraryError = packs.downloadAllError
        }
        if includeModel, modelBytes > 0 { model.download() }
        if regionBytes > 0, let selectedRegion { region.start(selectedRegion) }
    }

    private func updateCapacity() {
        availableBytes = (try? URL.applicationSupportDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        ))?.volumeAvailableCapacityForImportantUsage
    }

    private func formatted(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}
