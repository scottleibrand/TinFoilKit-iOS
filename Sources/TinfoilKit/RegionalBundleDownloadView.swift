import SwiftUI

struct RegionalBundleDownloadView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var region = RegionalDownloadController.shared
    @State private var manifestURL = ""
    @State private var checksum = ""
    @State private var selection: RegionalBundleCatalog.Entry?
    @State private var cellular = false
    @State private var inputError: String?
    @State private var confirmingDiscard = false
    private let mapCenter: MapRoute.Point?

    init(initialSelection: RegionalBundleCatalog.Entry? = nil, mapCenter: MapRoute.Point? = nil) {
        _selection = State(initialValue: initialSelection)
        self.mapCenter = mapCenter
    }

    var body: some View {
        NavigationStack {
            Form {
                if region.isRefreshing {
                    ProgressView("Checking for a pending download")
                } else if let pending = region.pending {
                    let manifest = pending.manifest
                    Section(manifest.region) {
                        LabeledContent("Edition", value: manifest.dataVersion)
                        LabeledContent("Download size",
                                       value: manifest.assets.downloadByteCount.formatted(.byteCount(style: .file)))
                        LabeledContent("Coverage", value: coverage(manifest.bounds))
                        Link("Data source", destination: manifest.source)
                        Link("\(manifest.attribution) · \(manifest.license)", destination: manifest.licenseURL)
                        LabeledContent("Network", value: pending.cellular ? "Wi-Fi and cellular" : "Wi-Fi only")
                    }
                    if let basemap = manifest.assets.basemap {
                        Section("Basemap") {
                            LabeledContent("Edition", value: basemap.dataVersion)
                            Link("Basemap source", destination: basemap.source)
                            Link("\(basemap.attribution) · \(basemap.license)", destination: basemap.licenseURL)
                        }
                    }
                } else if !region.invalidPending {
                    sourceSelection
                    Toggle("Allow cellular data", isOn: $cellular)
                        .disabled(region.isRunning)
                }

                Section {
                    if region.isRunning {
                        if let fraction = region.fraction {
                            ProgressView("Downloading regional bundle", value: fraction)
                        } else {
                            ProgressView(region.phase.label)
                        }
                        if region.canPause || region.isPausing {
                            Button(region.isPausing ? "Pausing…" : (region.pending == nil ? "Cancel" : "Pause download"),
                                   role: .cancel, action: region.pause)
                                .disabled(!region.canPause)
                        }
                    } else if !region.isRefreshing {
                        controls
                    }
                    if let error = inputError ?? region.error {
                        Text(error).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Download regional bundle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
            .confirmationDialog("Discard regional download?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard download", role: .destructive, action: region.discard)
            } message: {
                Text("Saved download files will be removed.")
            }
        }
        .task { await region.refresh() }
        .onChange(of: region.completedID) {
            if region.completedID != nil { dismiss() }
        }
    }

    @ViewBuilder
    private var controls: some View {
        if region.invalidPending {
            Button("Discard download", role: .destructive) { confirmingDiscard = true }
        } else if let pending = region.pending {
            Button(pending.started ? "Resume download" : "Download and install", action: region.resume)
            Button("Discard download", role: .destructive) { confirmingDiscard = true }
        } else if region.isReady {
            Button("Review download", action: loadManifest)
                .disabled(selection == nil && (manifestURL.isEmpty || checksum.isEmpty))
        } else {
            Button("Check again") { Task { await region.refresh() } }
        }
    }

    @ViewBuilder
    private var sourceSelection: some View {
        if let selection {
            Section("Selected region") {
                LabeledContent("Region", value: selection.region)
                LabeledContent("Edition", value: selection.edition)
                LabeledContent("Download size", value: selection.byteCount.formatted(.byteCount(style: .file)))
                Button("Choose another source") {
                    self.selection = nil
                    inputError = nil
                }
            }
            .disabled(region.isRunning)
        } else {
            let entries = RegionalBundleCatalog.entries
            if !entries.isEmpty {
                let coveringCenter = RegionalBundleCatalog.covering(mapCenter, in: entries)
                let coveredIDs = Set(coveringCenter.map(\.id))
                if !coveringCenter.isEmpty {
                    Section("Covers map center") {
                        regionButtons(coveringCenter)
                    }
                    .disabled(region.isRunning)
                }
                Section {
                    regionButtons(entries.filter { !coveredIDs.contains($0.id) })
                } header: {
                    if coveredIDs.count < entries.count {
                        Text(coveringCenter.isEmpty ? "Named regions" : "Other regions")
                    }
                } footer: {
                    if mapCenter != nil && coveringCenter.isEmpty {
                        Text("No named bundle covers the center of this map.")
                    }
                    Text("These bundles include a basemap, address and service search, and walking and driving data.")
                }
                .disabled(region.isRunning)
            }
            Section {
                TextField("HTTPS manifest URL", text: $manifestURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Manifest SHA-256", text: $checksum)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Publisher manifest")
            } footer: {
                Text("Use an HTTPS link and a SHA-256 you received from a trusted source.")
            }
            .disabled(region.isRunning)
        }
    }

    private func regionButtons(_ entries: [RegionalBundleCatalog.Entry]) -> some View {
        ForEach(entries) { entry in
            Button {
                selection = entry
                inputError = nil
            } label: {
                VStack(alignment: .leading) {
                    Text(entry.region)
                    Text(entry.byteCount.formatted(.byteCount(style: .file)))
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
            }
            .accessibilityIdentifier("regional-catalog-\(entry.id)")
        }
    }

    private func coverage(_ bounds: RoutingPack.Bounds) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(3))
        return "Lat \(bounds.south.formatted(format))…\(bounds.north.formatted(format)), lon \(bounds.west.formatted(format))…\(bounds.east.formatted(format))"
    }

    private func loadManifest() {
        inputError = nil
        do {
            if let selection {
                region.review(.catalog(selection), cellular: cellular)
            } else {
                let source = try RegionalBundleDownloadSource(url: manifestURL, sha256: checksum)
                region.review(.publisher(source), cellular: cellular)
            }
        } catch {
            inputError = error.localizedDescription
        }
    }
}
