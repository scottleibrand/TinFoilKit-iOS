import SwiftUI

struct PortableLibraryView: View {
    private enum Item: Identifiable {
        case pack(PortableLibraryFolder.Match)
        case region(PortableLibraryFolder.RegionalMatch)

        var id: String {
            switch self {
            case .pack(let pack): "pack/" + pack.id
            case .region(let region): "region/" + region.id
            }
        }

        var title: String {
            switch self {
            case .pack(let pack): pack.pack.title
            case .region(let region): region.entry.region
            }
        }

        var detail: String {
            let edition: String
            let bytes: Int64
            switch self {
            case .pack(let pack):
                edition = "Library · " + pack.pack.version
                bytes = pack.bytes
            case .region(let region):
                edition = "Map and directions · " + region.entry.edition
                bytes = region.bytes
            }
            return edition + " · " + bytes.formatted(.byteCount(style: .file))
        }
    }

    @ObservedObject var downloads: PackDownloads
    @State private var choosingFolder = false
    @State private var folder: URL?
    @State private var items: [Item] = []
    @State private var selected: Set<String> = []
    @State private var installedRegions: Set<String> = []
    @State private var scanTask: Task<Void, Never>?
    @State private var installTask: Task<Void, Never>?
    @State private var current: Item?
    @State private var progress = 0.0
    @State private var issues: [String: String] = [:]
    @State private var status: String?
    @State private var mapNotice: String?
    private let regionStorage = RegionalBundleStorage()

    private var chosen: [Item] {
        items.filter { selected.contains($0.id) && canInstall($0) }
    }

    var body: some View {
        Form {
            Section {
                Button("Choose folder", systemImage: "folder") { choosingFolder = true }
                    .disabled(scanTask != nil || installTask != nil || downloads.restoring)
                if let folder { Text(folder.lastPathComponent).foregroundStyle(.secondary) }
                if scanTask != nil { ProgressView("Checking folder") }
                if let status { Text(status).foregroundStyle(.secondary) }
                if let mapNotice { Text(mapNotice).foregroundStyle(.secondary) }
            } footer: {
                Text("Choose a kit folder from another device or a folder of catalog ZIM files. In desktop Tinfoil Kit, choose downloads/library for books.")
            }

            if !items.isEmpty {
                Section {
                    ForEach(items, content: itemRow)
                    if let current { installProgress(current) }
                    if let installTask {
                        Button("Stop installing", role: .cancel) { installTask.cancel() }
                    } else {
                        Button("Install selected content", systemImage: "square.and.arrow.down", action: install)
                            .disabled(chosen.isEmpty)
                    }
                } header: {
                    Text("Matching editions")
                } footer: {
                    Text("The app checks each edition against its publisher checksums. Completed items stay installed if you stop. The originals stay in Files.")
                }
            }
        }
        .navigationTitle("Install from Files")
        .sheet(isPresented: $choosingFolder) {
            DocumentFolderPicker { url in
                choosingFolder = false
                if let url { scan(url) }
            }
        }
        .onDisappear {
            scanTask?.cancel()
            installTask?.cancel()
        }
    }

    @ViewBuilder
    private func installProgress(_ item: Item) -> some View {
        switch item {
        case .pack where progress < 1:
            ProgressView(value: progress) { Text("Copying \(item.title)") }
        case .pack, .region:
            ProgressView("Verifying and installing \(item.title)")
        }
    }

    private func itemRow(_ item: Item) -> some View {
        let available = canInstall(item)
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { available && selected.contains(item.id) },
                set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                    Text(item.detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(!available || installTask != nil)
            if isInstalled(item) {
                Label("Installed", systemImage: "checkmark.circle").font(.footnote)
            } else if let issue = issues[item.id] {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
            } else if !available && current?.id != item.id {
                Text("An archive operation is pending.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func isInstalled(_ item: Item) -> Bool {
        switch item {
        case .pack(let match):
            if case .installed = downloads.statuses[match.id] { return true }
            return false
        case .region:
            return installedRegions.contains(item.id)
        }
    }

    private func canInstall(_ item: Item) -> Bool {
        switch item {
        case .pack(let match): downloads.canInstallLocalCopy(match.pack)
        case .region: !isInstalled(item)
        }
    }

    private func scan(_ url: URL) {
        let catalog = PackDownloads.catalog
        folder = url
        items = []
        selected = []
        installedRegions = []
        issues = [:]
        status = nil
        mapNotice = nil
        scanTask = Task {
            defer { scanTask = nil }
            let worker = Task.detached(priority: .userInitiated) {
                try PortableLibraryFolder.scan(url, catalog: catalog)
            }
            do {
                let found = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                let regions = try await regionStorage.installedBundles()
                try Task.checkCancellation()
                items = found.packs.map(Item.pack) + found.regions.map(Item.region)
                installedRegions = Set(found.regions.filter { match in
                    regions.contains { $0.isUsable && $0.manifest == match.manifest }
                }.map { Item.region($0).id })
                selected = Set(items.filter(canInstall).map(\.id))
                if items.isEmpty { status = "No matching catalog editions. For another ZIM, use Import from Files in Library." }
            } catch is CancellationError {
            } catch {
                status = error.localizedDescription
            }
        }
    }

    private func install() {
        guard installTask == nil, let folder else { return }
        let batch = chosen
        guard !batch.isEmpty else { return }
        status = nil
        mapNotice = nil
        installTask = Task {
            let accessed = folder.startAccessingSecurityScopedResource()
            defer {
                if accessed { folder.stopAccessingSecurityScopedResource() }
                current = nil
                installTask = nil
            }
            var succeeded = 0
            var firstRegion: RegionalBundleStorage.Installed?
            for item in batch {
                if Task.isCancelled { break }
                current = item
                progress = 0
                issues[item.id] = nil
                do {
                    switch item {
                    case .pack(let match):
                        try await downloads.installLocalCopy(match) { fraction in
                            Task { @MainActor in
                                if current?.id == item.id { progress = max(progress, fraction) }
                            }
                        }
                    case .region(let match):
                        let installed = try await regionStorage.install(match.folder, matchingManifestSHA256: match.entry.source.sha256)
                        installedRegions.insert(item.id)
                        if firstRegion == nil { firstRegion = installed }
                    }
                    succeeded += 1
                    selected.remove(item.id)
                } catch is CancellationError {
                    break
                } catch {
                    issues[item.id] = error.localizedDescription
                }
            }
            current = nil
            if let firstRegion {
                mapNotice = await RegionalDownloadController.selectBasemap(of: firstRegion, in: MapStorage())
                NotificationCenter.default.post(name: .offlineSetupRegionalBundleInstalled, object: nil)
            }
            if Task.isCancelled {
                status = "Installation stopped. \(succeeded) of \(batch.count) selected items installed."
            } else {
                status = "Installed \(succeeded) of \(batch.count) selected items."
            }
        }
    }
}
