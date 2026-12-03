import SwiftUI

struct PortableKitExportView: View {
    private struct ReviewKey: Hashable {
        let folder: URL
        let packs: Set<UUID>
        let regions: Set<UUID>
        let revision: UUID
    }

    @State private var options: PortableKitExport.Options?
    @State private var selectedPacks: Set<UUID> = []
    @State private var selectedRegions: Set<UUID> = []
    @State private var choosingFolder = false
    @State private var destination: URL?
    @State private var reviewRevision = UUID()
    @State private var reviewedKey: ReviewKey?
    @State private var review: PortableKitExport.Review?
    @State private var reviewIssue: String?
    @State private var fitIssue: String?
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

    private var reviewKey: ReviewKey? {
        guard let destination, selected != nil else { return nil }
        return ReviewKey(folder: destination, packs: selectedPacks, regions: selectedRegions, revision: reviewRevision)
    }

    var body: some View {
        Form {
            if let options {
                if !options.packs.isEmpty || !options.regions.isEmpty {
                    Section {
                        Menu("Copy preset", systemImage: "checklist") {
                            ForEach(PortableKitSelection.Preset.allCases) { preset in
                                Button(preset.title) {
                                    choose(PortableKitSelection.options(options, preset: preset))
                                }
                            }
                        }
                        .disabled(exportTask != nil)
                    }
                }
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
                        exportReview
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
        .task(id: reviewKey) { await reviewDestination(reviewKey) }
        .sheet(isPresented: $choosingFolder) {
            DocumentFolderPicker { url in
                choosingFolder = false
                if let url {
                    destination = url
                    reviewRevision = UUID()
                    fitIssue = nil
                }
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

    @ViewBuilder private var exportReview: some View {
        if let destination {
            LabeledContent("Destination", value: destination.lastPathComponent)
        }
        Button(destination == nil ? "Choose destination" : "Change destination", systemImage: "folder") {
            choosingFolder = true
        }
        .disabled(selected == nil)

        if let destination, let reviewKey {
            if reviewedKey != reviewKey {
                ProgressView("Checking destination")
            } else if let review {
                LabeledContent("Kit size", value: size(review.totalBytes))
                if review.remainingBytes < review.totalBytes {
                    LabeledContent("Left to copy", value: size(review.remainingBytes))
                }
                if let available = review.availableBytes {
                    LabeledContent("Available space", value: size(available))
                } else {
                    Text("Files didn’t report the available space. The destination will be checked again when copying starts.")
                        .foregroundStyle(.secondary)
                }
                if let shortfall = review.shortfall, shortfall > 0 {
                    Text("This export needs \(size(shortfall)) more space.")
                        .foregroundStyle(.secondary)
                    Button("Fit selected editions to space") { fit(review) }
                    Button("Check destination again") { reviewRevision = UUID() }
                    if let fitIssue { Text(fitIssue).foregroundStyle(.secondary) }
                }
                Button(paused ? "Resume export" : "Export kit", systemImage: "square.and.arrow.up") {
                    export(to: destination)
                }
                .disabled((review.shortfall ?? 0) > 0)
            } else if let reviewIssue {
                Text(reviewIssue).foregroundStyle(.secondary)
                Button("Check destination again") { reviewRevision = UUID() }
            }
        } else if let selected, let bytes = PortableKitSelection.contentBytes(selected) {
            LabeledContent("Selected content", value: size(bytes))
        }
    }

    private func reviewDestination(_ key: ReviewKey?) async {
        guard let key, let selected else { return }
        fitIssue = nil
        do {
            let result = try await exporter.review(selected, at: key.folder)
            try Task.checkCancellation()
            guard reviewKey == key else { return }
            review = result
            reviewIssue = nil
            reviewedKey = key
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, reviewKey == key else { return }
            review = nil
            reviewIssue = error.localizedDescription
            reviewedKey = key
        }
    }

    private func choose(_ options: PortableKitExport.Options) {
        paused = false
        selectedPacks = Set(options.packs.map(\.id))
        selectedRegions = Set(options.regions.map(\.id))
        reviewRevision = UUID()
    }

    private func fit(_ review: PortableKitExport.Review) {
        guard let selected, let available = review.availableBytes,
              let selectedBytes = PortableKitSelection.contentBytes(selected) else { return }
        let guides = max(0, review.totalBytes - selectedBytes)
        let budget = max(0, max(0, available) - guides)
        let fitted = PortableKitSelection.options(selected, preset: .everything, fitting: budget)
        guard !fitted.packs.isEmpty || !fitted.regions.isEmpty else {
            fitIssue = "None of the selected editions fit. Free up space or choose another destination."
            return
        }
        choose(fitted)
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private func selection(_ id: UUID, in ids: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { ids.wrappedValue.contains(id) },
            set: { enabled in
                paused = false
                if enabled { ids.wrappedValue.insert(id) } else { ids.wrappedValue.remove(id) }
                reviewRevision = UUID()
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
                reviewRevision = UUID()
            }
            do {
                let output = try await exporter.export(selected, to: url) { fraction in
                    Task { @MainActor in
                        if exportID == id { progress = max(progress, fraction) }
                    }
                }
                savedFolder = output.lastPathComponent
                destination = nil
            } catch is CancellationError {
                if exportID == id { paused = true }
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}
