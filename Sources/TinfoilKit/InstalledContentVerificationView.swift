import SwiftUI
import ZIMArchive

struct InstalledContentVerificationView: View {
    @ObservedObject var packs: PackDownloads
    @ObservedObject private var offlineModel = OfflineModelStore.shared
    @ObservedObject private var regions = RegionalDownloadController.shared
    @State private var task: Task<Void, Never>?
    @State private var current: String?
    @State private var total = 0
    @State private var reports: [Report] = []
    @State private var summary: String?
    @State private var pendingRepair: RepairRequest?
    @State private var repairMessage: String?
    @State private var startedRegionalRepair = false

    var body: some View {
        List {
            Section {
                Button("Check file sizes", systemImage: "doc.text.magnifyingglass") { start(checksums: false) }
                    .disabled(task != nil)
                Button("Verify checksums", systemImage: "checkmark.shield") { start(checksums: true) }
                    .disabled(task != nil)
                if task != nil {
                    if let current {
                        ProgressView(value: Double(reports.count), total: Double(max(1, total))) {
                            Text("Checking \(current)")
                        }
                    } else {
                        ProgressView("Finding installed content")
                    }
                    Button("Cancel check", role: .cancel) { task?.cancel() }
                }
                if let summary { Text(summary).foregroundStyle(.secondary) }
            } footer: {
                Text("Check installed books, regional bundles, and the downloaded model. A checksum check reads the files and can take time for large downloads.")
            }
            if !reports.isEmpty {
                Section("Results") {
                    ForEach(reports) { report in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(report.title, systemImage: report.failed ? "exclamationmark.triangle" : "checkmark.circle")
                            Text(report.detail).font(.subheadline).foregroundStyle(.secondary)
                            if let repair = report.repair, canRepair(repair) {
                                Button(repair.buttonTitle) { pendingRepair = RepairRequest(reportID: report.id, repair: repair) }
                                    .buttonStyle(.borderless)
                                    .disabled(task != nil)
                            }
                        }
                    }
                }
            }
            if let message = startedRegionalRepair ? regions.error ?? repairMessage : repairMessage {
                Section { Text(message) }
            }
        }
        .navigationTitle("Verify installed content")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { task?.cancel() }
        .confirmationDialog("Redownload offline content?", isPresented: Binding(
            get: { pendingRepair != nil },
            set: { if !$0 { pendingRepair = nil } }
        ), titleVisibility: .visible, presenting: pendingRepair) { request in
            Button("Redownload on Wi-Fi") {
                guard canRepair(request.repair) else { return }
                do {
                    switch request.repair {
                    case .archive(let archive): try packs.repair(archive)
                    case .model: try offlineModel.repairInstalledModel()
                    case .bundle(let target):
                        startedRegionalRepair = true
                        regions.repair(target)
                    }
                    if let index = reports.firstIndex(where: { $0.id == request.reportID }) {
                        reports[index].repair = nil
                    }
                    repairMessage = "Redownload queued. Run another check when it finishes."
                } catch {
                    repairMessage = error.localizedDescription
                }
            }
        } message: { request in
            Text(confirmationMessage(for: request.repair))
        }
    }

    private func canRepair(_ repair: Repair) -> Bool {
        switch repair {
        case .archive(let archive): packs.canRepair(archive)
        case .model: DownloadedLanguageModel.isSupported && offlineModel.canRepairInstalledModel
        case .bundle(let target): regions.repairEntry(for: target) != nil
        }
    }

    private func confirmationMessage(for repair: Repair) -> String {
        switch repair {
        case .archive(let archive):
            return "\(archive.title) will be replaced after the new file passes verification."
        case .model(let artifact):
            let size = artifact.download.byteCount.formatted(.byteCount(style: .file))
            return "The damaged \(artifact.name) will be removed. Its \(size) replacement is downloaded over Wi-Fi and verified before use."
        case .bundle(let target):
            let size = target.manifest.assets.downloadByteCount.formatted(.byteCount(style: .file))
            return "Repairing \(target.manifest.region) reuses verified files and may download up to \(size) over Wi-Fi. The current bundle stays in place until the replacement passes verification."
        }
    }

    private func start(checksums: Bool) {
        guard task == nil else { return }
        reports = []
        summary = nil
        repairMessage = nil
        startedRegionalRepair = false
        current = nil
        total = 0
        task = Task {
            defer {
                current = nil
                task = nil
            }
            let library = InstalledLibrary.standard
            let bundles = RegionalBundleStorage()
            var items: [Item] = []
            do {
                let inventory = try await library.verificationInventory()
                items += inventory.archives.map(Item.archive)
                items += inventory.damaged.map {
                    .unreadable("Archive \($0.uuidString.prefix(8))",
                                "The installed archive or its manifest is missing or unreadable. Check the damaged archives in Library.")
                }
            } catch {
                items.append(.unreadable("Library", error.localizedDescription))
            }
            do {
                items += try await bundles.installedBundles().map(Item.bundle)
                items += try await bundles.damagedBundleFolders().map {
                    .unreadable("Regional bundle \($0.uuidString.prefix(8))",
                                "The installed bundle manifest is missing or unreadable. Download the region again from Map.")
                }
            } catch {
                items.append(.unreadable("Regional bundles", error.localizedDescription))
            }
            if offlineModel.hasInstalledModelFiles { items.append(.model(offlineModel.artifact)) }
            total = items.count
            for item in items {
                guard !Task.isCancelled else { break }
                current = item.title
                do {
                    switch item {
                    case .archive(let archive):
                        try await library.verifyArchive(archive, checksums: checksums)
                    case .bundle(let installed):
                        try await bundles.verifyInstalledBundle(installed, checksums: checksums)
                    case .model:
                        try await offlineModel.verifyInstalledModel(checksums: checksums)
                    case .unreadable(_, let detail):
                        reports.append(Report(title: item.title, detail: detail, failed: true, repair: nil))
                        continue
                    }
                    try Task.checkCancellation()
                    reports.append(Report(title: item.title, detail: checksums ? "Checksums verified" : "File sizes checked",
                                          failed: false, repair: nil))
                } catch is CancellationError {
                    break
                } catch {
                    if Task.isCancelled { break }
                    reports.append(Report(title: item.title, detail: error.localizedDescription,
                                          failed: true, repair: item.repair))
                }
            }
            if Task.isCancelled {
                summary = "Check canceled after \(reports.count) of \(total) items."
            } else if items.isEmpty {
                summary = "No installed books, regional bundles, or downloaded model to check."
            } else {
                let issues = reports.filter(\.failed).count
                summary = issues == 0 ? "Checked \(reports.count) items. No issues found."
                    : "Checked \(reports.count) items. \(issues) need attention."
            }
        }
    }

    private enum Item {
        case archive(InstalledArchive)
        case bundle(RegionalBundleStorage.Installed)
        case model(OfflineModelArtifact)
        case unreadable(String, String)

        var title: String {
            switch self {
            case .archive(let archive): archive.title
            case .bundle(let bundle): bundle.manifest.region
            case .model(let artifact): artifact.name
            case .unreadable(let name, _): name
            }
        }

        var repair: Repair? {
            switch self {
            case .archive(let archive): .archive(archive)
            case .model(let artifact): .model(artifact)
            case .bundle(let target): .bundle(target)
            case .unreadable: nil
            }
        }
    }

    private enum Repair {
        case archive(InstalledArchive)
        case model(OfflineModelArtifact)
        case bundle(RegionalBundleStorage.Installed)

        var buttonTitle: String {
            switch self {
            case .archive: "Redownload verified edition"
            case .model: "Redownload model"
            case .bundle: "Repair regional bundle"
            }
        }
    }

    private struct RepairRequest {
        let reportID: UUID
        let repair: Repair
    }

    private struct Report: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let failed: Bool
        var repair: Repair?
    }
}
