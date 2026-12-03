import SwiftUI

struct MapDownloadsView: View {
    @ObservedObject var exploration: MapExploration
    @ObservedObject var areaDownload: MapAreaDownload
    let viewport: MapViewport?
    @Environment(\.dismiss) private var dismiss
    @State private var detailZoom = 15
    @State private var bytes: Int64?
    @State private var confirmingClear = false
    @State private var clearing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Automatic downloads", selection: Binding(
                        get: { exploration.policy }, set: exploration.setPolicy
                    )) {
                        ForEach(MapDownloadPolicy.allCases) { policy in Text(policy.title).tag(policy) }
                    }
                    Link("Map data provider", destination: URL(string: "https://source.coop/protomaps/openstreetmap")!)
                } footer: {
                    Text("Map tile requests reveal the areas you view to the map data provider. Saved tiles stay available offline when automatic downloads are off.")
                }
                Section {
                    areaControls
                } header: {
                    Text("Save an offline area")
                } footer: {
                    Text("Save the visible area over Wi-Fi. The provider receives requests for the selected area. Place search and directions require a regional bundle.")
                }
                Section {
                    LabeledContent("Saved tiles", value: bytes?.formatted(.byteCount(style: .file)) ?? "Checking…")
                    Button("Clear saved tiles", role: .destructive) { confirmingClear = true }
                } footer: {
                    Text("Imported and bundled maps are stored separately.")
                }
            }
            .disabled(clearing)
            .navigationTitle("Map downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .task(id: areaDownload.status == .saved) { await measure() }
            .confirmationDialog("Clear saved tiles and turn off automatic downloads?", isPresented: $confirmingClear,
                                titleVisibility: .visible) {
                Button("Clear saved tiles", role: .destructive) { Task { await clear() } }
            }
            .alert("Map downloads", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(error ?? "") }
        }
    }

    @ViewBuilder private var areaControls: some View {
        if let selection = areaDownload.selection {
            MapAreaDownloadControls(download: areaDownload, selection: selection)
        } else if let viewport {
            if areaDownload.status == .saved {
                Label("Selected area saved", systemImage: "checkmark.circle")
            }
            Picker("Map detail", selection: $detailZoom) {
                Text("Neighborhood overview").tag(12)
                Text("Local roads").tag(13)
                Text("Street detail").tag(14)
                Text("Most detail").tag(15)
            }
            if let selection = MapAreaSelection(viewport: viewport, detailZoom: detailZoom) {
                LabeledContent("Tiles to check", value: selection.tileCount.formatted())
                Button("Save visible area") { areaDownload.start(selection) }
            } else {
                Text("Zoom in on the map or choose less detail.").foregroundStyle(.secondary)
            }
        } else {
            Text("Open the map and pan to the area you want to save.").foregroundStyle(.secondary)
        }
    }

    private func measure() async {
        do { bytes = try await exploration.savedBytes() }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }

    private func clear() async {
        clearing = true
        defer { clearing = false }
        do {
            areaDownload.discard()
            try await exploration.clearSavedTiles()
            await measure()
        } catch { self.error = error.localizedDescription }
    }
}

struct MapAreaDownloadControls: View {
    @ObservedObject var download: MapAreaDownload
    let selection: MapAreaSelection
    var inGlobalDownloads = false

    private var identifierPrefix: String { inGlobalDownloads ? "global-" : "" }

    var body: some View {
        if case .saving(let completed) = download.status {
            ProgressView(value: Double(completed), total: Double(selection.tileCount)) {
                Text("Saving map tiles")
            } currentValueLabel: {
                Text("\(completed.formatted()) of \(selection.tileCount.formatted()) tiles")
            }
            Button("Pause area download", action: download.pause)
                .accessibilityIdentifier(identifierPrefix + "pause-map-area")
        } else {
            Text(download.status == .incomplete ? "Area download interrupted." : "Area download paused.")
            Button("Resume area download", action: download.resume)
                .accessibilityIdentifier(identifierPrefix + "resume-map-area")
            Button("Discard pending area", role: .cancel, action: download.discard)
                .accessibilityIdentifier(identifierPrefix + "discard-map-area")
        }
    }
}
