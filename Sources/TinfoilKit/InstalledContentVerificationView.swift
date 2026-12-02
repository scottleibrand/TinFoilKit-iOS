import SwiftUI
import ZIMArchive

struct InstalledContentVerificationView: View {
    @ObservedObject var packs: PackDownloads
    @ObservedObject private var offlineModel = OfflineModelStore.shared
    @State private var task: Task<Void, Never>?
    @State private var current: String?
    @State private var total = 0
    @State private var reports: [Report] = []
    @State private var summary: String?
    @State private var pendingRepair: InstalledArchive?
    @State private var repairMessage: String?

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
                            if report.failed, let archive = report.archive, packs.canRepair(archive) {
                                Button("Redownload verified edition") { pendingRepair = archive }
                                    .buttonStyle(.borderless)
                                    .disabled(task != nil)
                            }
                        }
                    }
                }
            }
            if let repairMessage { Section { Text(repairMessage) } }
        }
        .navigationTitle("Verify installed content")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { task?.cancel() }
        .confirmationDialog("Redownload this edition?", isPresented: Binding(
            get: { pendingRepair != nil },
            set: { if !$0 { pendingRepair = nil } }
        ), titleVisibility: .visible, presenting: pendingRepair) { archive in
            Button("Redownload on Wi-Fi") {
                guard packs.canRepair(archive) else { return }
                do {
                    try packs.repair(archive)
                    repairMessage = "Redownload queued. Verify the edition again after it finishes."
                } catch {
                    repairMessage = error.localizedDescription
                }
            }
        } message: { archive in
            Text("\(archive.title) will be replaced after the new file passes verification.")
        }
    }

    private func start(checksums: Bool) {
        guard task == nil else { return }
        reports = []
        summary = nil
        repairMessage = nil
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
            if offlineModel.hasInstalledModelFiles { items.append(.model(offlineModel.artifact.name)) }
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
                        reports.append(Report(title: item.title, detail: detail, failed: true, archive: nil))
                        continue
                    }
                    try Task.checkCancellation()
                    reports.append(Report(title: item.title, detail: checksums ? "Checksums verified" : "File sizes checked",
                                          failed: false, archive: nil))
                } catch is CancellationError {
                    break
                } catch {
                    if Task.isCancelled { break }
                    reports.append(Report(title: item.title, detail: error.localizedDescription,
                                          failed: true, archive: item.archive))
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
        case model(String)
        case unreadable(String, String)

        var title: String {
            switch self {
            case .archive(let archive): archive.title
            case .bundle(let bundle): bundle.manifest.region
            case .model(let name), .unreadable(let name, _): name
            }
        }

        var archive: InstalledArchive? {
            guard case .archive(let archive) = self else { return nil }
            return archive
        }
    }

    private struct Report: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
        let failed: Bool
        let archive: InstalledArchive?
    }
}
