import SwiftUI
import ZIMArchive

struct InstalledPackUpdatesView: View {
    @ObservedObject var downloads: PackDownloads
    let library: InstalledLibrary
    let onImport: () async -> Void
    @State private var scanTask: Task<Void, Never>?
    @State private var targetCount: Int?
    @State private var results: [InstalledPackUpdateScan.Result] = []
    @State private var failure: String?
    @State private var pendingUpdate: PackDownloads.CatalogUpdate?
    @State private var downloadError: String?

    var body: some View {
        List {
            let catalogUpdates = downloads.catalogUpdates
            if !catalogUpdates.isEmpty {
                Section("App catalog updates") {
                    ForEach(catalogUpdates) { update in
                        Button {
                            pendingUpdate = update
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(update.archive.title).font(.headline)
                                Text("Installed \(update.archive.pack?.version ?? "") · Available \(update.pack.version)")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(update.pack.sizeEstimate.formatted(.byteCount(style: .file)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.primary)
                        }
                        .accessibilityIdentifier("catalog-update-\(update.pack.editionKey)")
                    }
                }
            }
            Section {
                if scanTask != nil {
                    if let targetCount, targetCount > 0 {
                        ProgressView("Checked \(results.count) of \(targetCount) books",
                                     value: Double(results.count), total: Double(targetCount))
                    } else {
                        ProgressView("Checking installed books")
                    }
                    Button("Cancel check", role: .cancel) { scanTask?.cancel() }
                } else {
                    Button("Check now", systemImage: "arrow.clockwise", action: check)
                        .disabled(downloads.restoring)
                    if let summary { Text(summary).foregroundStyle(.secondary) }
                }
            } footer: {
                Text("Checks Kiwix for newer editions of supported installed books. It sends archive series names and lets you review each publisher file before downloading.")
            }
            let updates = results.filter { result in
                guard let book = result.book,
                      let edition = result.target.series.newerEdition(at: book.archiveURL) else { return false }
                return !catalogUpdates.contains { $0.pack.id == result.id && $0.pack.version >= edition }
            }
            if !updates.isEmpty {
                Section("Newer editions") {
                    ForEach(updates) { result in
                        if let book = result.book {
                            NavigationLink {
                                KiwixBookView(book: book, downloads: downloads, library: library, onImport: onImport,
                                              seriesPack: result.target.pack, requiresReplacement: true)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(result.target.pack.title)
                                    if let edition = result.target.series.newerEdition(at: book.archiveURL) {
                                        Text("Installed \(result.target.pack.version) · Available \(edition)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            let failed = results.filter { $0.error != nil }
            if !failed.isEmpty {
                Section("Couldn’t check") {
                    ForEach(failed) { result in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.target.pack.title)
                            if let error = result.error {
                                Text(error).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Book updates")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Update offline archive?",
            isPresented: Binding(get: { pendingUpdate != nil }, set: { if !$0 { pendingUpdate = nil } }),
            titleVisibility: .visible,
            presenting: pendingUpdate
        ) { update in
            Button("Update to \(update.pack.version)") {
                Task {
                    do { try await downloads.update(update.archive, to: update.pack) }
                    catch { downloadError = error.localizedDescription }
                }
            }
        } message: { update in
            Text("Download \(update.pack.sizeEstimate.formatted(.byteCount(style: .file))) over Wi-Fi. Your current edition stays available until the replacement has been verified and indexed.")
        }
        .alert("Couldn’t start the update", isPresented: Binding(
            get: { downloadError != nil }, set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(downloadError ?? "")
        }
        .onDisappear { scanTask?.cancel() }
    }

    private var summary: String? {
        if let failure { return failure }
        guard let targetCount else { return nil }
        if targetCount == 0 { return "No installed books support an online edition check." }
        if results.count < targetCount { return "Checked \(results.count) of \(targetCount) books before stopping." }
        if results.allSatisfy({ $0.book == nil && $0.error == nil }) { return "Kiwix returned no newer editions." }
        return nil
    }

    private func check() {
        guard scanTask == nil else { return }
        targetCount = nil
        results = []
        failure = nil
        scanTask = Task {
            defer { scanTask = nil }
            do {
                let targets = InstalledPackUpdateScan.targets(from: try await library.archives())
                try Task.checkCancellation()
                targetCount = targets.count
                for target in targets {
                    let result = try await InstalledPackUpdateScan.check(target)
                    try Task.checkCancellation()
                    results.append(result)
                }
            } catch where Task.isCancelled {
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
