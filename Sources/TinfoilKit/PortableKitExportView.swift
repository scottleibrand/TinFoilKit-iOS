import SwiftUI

struct PortableKitExportView: View {
    @State private var options: PortableKitExport.Options?
    @State private var selectedPacks: Set<UUID> = []
    @State private var selectedRegions: Set<UUID> = []
    @State private var choosingFolder = false
    @State private var exportTask: Task<Void, Never>?
    @State private var exportID: UUID?
    @State private var progress = 0.0
    @State private var paused = false
    @State private var savedFolder: String?
    @State private var issue: String?
    private let exporter = PortableKitExport()

    private var selected: PortableKitExport.Options? {
        guard let options else { return nil }
        let packs = options.packs.filter { selectedPacks.contains($0.id) }
        let regions = options.regions.filter { selectedRegions.contains($0.id) }
        return packs.isEmpty && regions.isEmpty ? nil : .init(packs: packs, regions: regions)
    }

    var body: some View {
        Form {
            if let options {
                if !options.packs.isEmpty {
                    Section("Library") {
                        ForEach(options.packs) { archive in
                            Toggle(isOn: selection(archive.id, in: $selectedPacks)) {
                                edition(archive.title, version: archive.pack?.version ?? "", bytes: archive.byteCount)
                            }
                            .disabled(exportTask != nil)
                        }
                    }
                }
                if !options.regions.isEmpty {
                    Section("Map and directions") {
                        ForEach(options.regions) { region in
                            Toggle(isOn: selection(region.id, in: $selectedRegions)) {
                                edition(region.manifest.region, version: region.manifest.dataVersion,
                                        bytes: region.manifest.assets.downloadByteCount)
                            }
                            .disabled(exportTask != nil)
                        }
                    }
                }

                Section {
                    if exportTask != nil {
                        ProgressView(value: progress) {
                            Text(progress < 0.5 ? "Saving offline kit" : "Checking saved files")
                        }
                        Button("Pause export") { exportTask?.cancel() }
                    } else if options.packs.isEmpty && options.regions.isEmpty {
                        Text("Install Offline Starter or a published regional bundle to export a kit.")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Choose destination", systemImage: "folder") { choosingFolder = true }
                            .disabled(selected == nil)
                        if paused {
                            Text("Export paused. Choose the same folder and editions to continue.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("The kit includes the selected public editions and their source notices. If interrupted, choose the same folder and editions to reuse files already copied.")
                }
            } else if let issue {
                Button("Check again") { Task { await load() } }
                Text(issue).foregroundStyle(.secondary)
            } else {
                ProgressView("Checking available editions")
            }
        }
        .navigationTitle("Export offline kit")
        .task { await load() }
        .sheet(isPresented: $choosingFolder) {
            DocumentFolderPicker { url in
                choosingFolder = false
                if let url { export(to: url) }
            }
        }
        .alert("Offline kit saved", isPresented: Binding(
            get: { savedFolder != nil }, set: { if !$0 { savedFolder = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Open START-HERE.html in \(savedFolder ?? "") for setup instructions, or choose the whole folder in Install offline kit from Files on another device.")
        }
        .alert("Couldn’t export offline kit", isPresented: Binding(
            get: { issue != nil && options != nil }, set: { if !$0 { issue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(issue ?? "")
        }
        .onDisappear { exportTask?.cancel() }
    }

    private func selection(_ id: UUID, in ids: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { ids.wrappedValue.contains(id) },
            set: { enabled in
                if enabled { ids.wrappedValue.insert(id) } else { ids.wrappedValue.remove(id) }
            }
        )
    }

    private func edition(_ title: String, version: String, bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text("\(version) · \(bytes.formatted(.byteCount(style: .file)))")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func load() async {
        guard options == nil else { return }
        issue = nil
        do {
            let available = try await exporter.available()
            try Task.checkCancellation()
            options = available
            selectedPacks = Set(available.packs.map(\.id))
            selectedRegions = Set(available.regions.map(\.id))
        } catch is CancellationError {
        } catch {
            issue = error.localizedDescription
        }
    }

    private func export(to url: URL) {
        guard exportTask == nil, let selected else { return }
        let id = UUID()
        exportID = id
        progress = 0
        issue = nil
        paused = false
        exportTask = Task {
            defer {
                exportTask = nil
                exportID = nil
            }
            do {
                let output = try await exporter.export(selected, to: url) { fraction in
                    Task { @MainActor in
                        if exportID == id { progress = max(progress, fraction) }
                    }
                }
                savedFolder = output.lastPathComponent
            } catch is CancellationError {
                if exportID == id { paused = true }
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}
