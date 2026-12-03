import SwiftUI

struct InstalledRegionalBundlesView: View {
    let storage: RegionalBundleStorage
    let onRemove: () async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var bundles: [RegionalBundleStorage.Installed]?
    @State private var pendingRemoval: RegionalBundleStorage.Installed?
    @State private var removing = false
    @State private var choosingDestination: RegionalBundleStorage.Installed?
    @State private var exportTask: Task<Void, Never>?
    @State private var exportID: UUID?
    @State private var exportProgress = 0.0
    @State private var savedFolder: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let bundles {
                    if bundles.isEmpty {
                        Text("No regional bundles installed").foregroundStyle(.secondary)
                    }
                    ForEach(bundles) { installed in
                        bundleSection(installed)
                    }
                } else {
                    ProgressView("Loading regional bundles")
                }
            }
            .disabled(removing || exportTask != nil)
            .navigationTitle("Installed regional bundles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if exportTask != nil {
                    ToolbarItem(placement: .principal) {
                        ProgressView(value: exportProgress) {
                            Text(exportProgress < 0.5 ? "Exporting bundle" : "Checking saved files")
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { exportTask?.cancel() }
                    }
                } else if removing {
                    ToolbarItem(placement: .confirmationAction) { ProgressView("Removing bundle") }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
            .task { await reload() }
            .sheet(item: $choosingDestination) { installed in
                DocumentFolderPicker { destination in
                    choosingDestination = nil
                    if let destination { export(installed, to: destination) }
                }
            }
            .confirmationDialog("Remove regional bundle?", isPresented: Binding(
                get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { installed in
                Button("Remove \(installed.manifest.region)", role: .destructive) {
                    Task { await remove(installed) }
                }
            } message: { installed in
                if installed.manifest.assets.basemap != nil {
                    Text("This removes the bundle's basemap, offline place data, and routing graph.")
                } else {
                    Text("This removes the bundle's offline place data and routing graph.")
                }
            }
            .alert("Regional bundle error", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(error ?? "") }
            .alert("Bundle saved to Files", isPresented: Binding(
                get: { savedFolder != nil }, set: { if !$0 { savedFolder = nil } }
            )) { Button("OK", role: .cancel) {} } message: {
                Text("Import the saved \(savedFolder ?? "") folder from Map on another device.")
            }
        }
        .interactiveDismissDisabled(removing || exportTask != nil)
        .onDisappear { exportTask?.cancel() }
    }

    private func bundleSection(_ installed: RegionalBundleStorage.Installed) -> some View {
        let manifest = installed.manifest
        return Section(manifest.region) {
            if !installed.isUsable {
                Text("Some files are missing or damaged. Remove this edition and import it again.")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Edition", value: manifest.dataVersion)
            LabeledContent("Place data", value: manifest.assets.places.byteCount.formatted(.byteCount(style: .file)))
            LabeledContent("Routing", value: manifest.assets.routing.byteCount.formatted(.byteCount(style: .file)))
            Link("Data source", destination: manifest.source)
            Link("\(manifest.attribution) · \(manifest.license)", destination: manifest.licenseURL)
            if let basemap = manifest.assets.basemap {
                LabeledContent("Basemap", value: basemap.byteCount.formatted(.byteCount(style: .file)))
                LabeledContent("Basemap edition", value: basemap.dataVersion)
                Link("Basemap source", destination: basemap.source)
                Link("\(basemap.attribution) · \(basemap.license)", destination: basemap.licenseURL)
            }
            if RegionalBundleStorage.canExport(installed) {
                Button("Export bundle to Files", systemImage: "square.and.arrow.up") {
                    choosingDestination = installed
                }
                .accessibilityIdentifier("export-regional-bundle-\(manifest.region)")
            }
            Button("Remove regional bundle", role: .destructive) { pendingRemoval = installed }
                .accessibilityIdentifier("remove-regional-bundle-\(manifest.region)")
        }
    }

    private func reload() async {
        do { bundles = try await storage.installedBundles() }
        catch {
            bundles = []
            self.error = error.localizedDescription
        }
    }

    private func remove(_ installed: RegionalBundleStorage.Installed) async {
        guard !removing else { return }
        removing = true
        defer { removing = false }
        do {
            try await storage.remove(installed.id)
            bundles?.removeAll { $0.id == installed.id }
            try await onRemove()
        } catch { self.error = error.localizedDescription }
    }

    private func export(_ installed: RegionalBundleStorage.Installed, to folder: URL) {
        guard !removing, exportTask == nil else { return }
        let id = UUID()
        exportID = id
        exportProgress = 0
        exportTask = Task {
            defer {
                exportID = nil
                exportTask = nil
            }
            do {
                let saved = try await storage.export(installed, to: folder) { fraction in
                    Task { @MainActor in
                        if exportID == id { exportProgress = max(exportProgress, fraction) }
                    }
                }
                savedFolder = saved.lastPathComponent
            } catch is CancellationError {
            } catch { self.error = error.localizedDescription }
        }
    }
}
