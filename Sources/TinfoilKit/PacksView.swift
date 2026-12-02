import SwiftUI
import ZIMArchive

struct PacksView: View {
    @ObservedObject var downloads: PackDownloads
    let library: InstalledLibrary
    let onPublisherImport: () async -> Void
    @State private var language: PackCatalog.Language?

    var body: some View {
        List {
            Section("Library downloads") {
                Picker("Language", selection: $language) {
                    Text("All languages").tag(nil as PackCatalog.Language?)
                    ForEach(PackCatalog.Language.allCases, id: \.self) { option in
                        Text(option.title).tag(Optional(option))
                    }
                }
                ForEach(PackCatalog.Preset.allCases, id: \.self) { preset in
                    let bytes = downloads.sizeEstimate(for: preset, language: language)
                    Button {
                        downloads.start(preset, language: language)
                    } label: {
                        HStack {
                            Label(preset.action, systemImage: "arrow.down.circle")
                            if !downloads.restoring, bytes > 0 {
                                Spacer()
                                Text(bytes.formatted(.byteCount(style: .file)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier(preset.action)
                    .disabled(downloads.restoring || bytes == 0)
                }
                if let error = downloads.downloadAllError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Essentials includes compact references. Recommended uses larger Wikipedia selections and includes repair guides where available. Pick a language to include its optional Essentials and Recommended editions. Download all includes all current catalog packs in the selected languages. Bulk downloads use Wi-Fi.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let error = PackCatalog.loadError {
                Text(error).foregroundStyle(.secondary)
            }
            NavigationLink {
                InstalledPackUpdatesView(downloads: downloads, library: library, onImport: onPublisherImport)
            } label: {
                Label("Check installed books for updates", systemImage: "arrow.clockwise")
            }
            NavigationLink {
                KiwixDiscoveryView(downloads: downloads, library: library, onImport: onPublisherImport)
            } label: {
                Label("Find publisher books", systemImage: "magnifyingglass")
            }
            NavigationLink {
                PortableLibraryView(downloads: downloads)
            } label: {
                Label("Install offline kit from Files", systemImage: "folder")
            }
            if !downloads.publisherDownloads.isEmpty {
                Section("Publisher downloads") {
                    ForEach(downloads.publisherDownloads, id: \.editionKey) { pack in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(pack.title).font(.headline)
                            Text(pack.sizeEstimate.formatted(.byteCount(style: .file))).font(.footnote)
                            Text(pack.attribution).font(.footnote)
                            PackDownloadControls(downloads: downloads, pack: pack)
                        }
                    }
                }
            }
            ForEach(PackCatalog.Section.allCases, id: \.self) { section in
                let entries = PackCatalog.entries.filter {
                    $0.section == section && (language == nil || $0.language == language)
                }
                if !entries.isEmpty {
                    Section(section.title) {
                        ForEach(entries, content: row)
                    }
                }
            }
        }
        .navigationTitle("Content packs")
    }

    private func row(for entry: PackDownloads.CatalogEntry) -> some View {
        let pack = entry.pack
        return VStack(alignment: .leading, spacing: 8) {
            Text(pack.title).font(.headline)
            if let detail = entry.detail {
                Text(detail)
            }
            Text("\(pack.version) · \(pack.sizeEstimate.formatted(.byteCount(style: .file)))")
                .font(.footnote)
            if entry.individualDownloadOnly == true, PackCatalog.bundledCopy(for: pack) == nil {
                Text("Included in Download all").font(.footnote).foregroundStyle(.secondary)
            }
            if !entry.isDefault {
                Text("Earlier edition").font(.footnote).foregroundStyle(.secondary)
            }
            Text(pack.attribution)
                .font(.footnote)
            if let termsURL = entry.termsURL {
                Link("Content license", destination: termsURL).font(.footnote)
            }
            PackDownloadControls(downloads: downloads, pack: pack)
            if entry.isDefault, KiwixCatalog.EditionSeries(archiveURL: pack.source) != nil {
                NavigationLink {
                    KiwixDiscoveryView(downloads: downloads, library: library, onImport: onPublisherImport,
                                       seriesPack: pack)
                } label: {
                    Label("Find newer publisher editions", systemImage: "magnifyingglass")
                }
            }
        }
    }
}

struct PackDownloadControls: View {
    @ObservedObject var downloads: PackDownloads
    let pack: PublishedPack
    var replacementTarget: InstalledArchive? = nil
    @State private var confirmingCellular = false
    @State private var bundledInstallError: String?

    var body: some View {
        controls
            .alert("Couldn’t install the bundled archive", isPresented: Binding(
                get: { bundledInstallError != nil },
                set: { if !$0 { bundledInstallError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(bundledInstallError ?? "")
            }
            .alert("Allow cellular data for this pack?", isPresented: $confirmingCellular) {
                Button("Allow cellular data") {
                    downloads.start(pack, network: .cellularAllowed, replacing: replacementTarget)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\(pack.title) · \(pack.sizeEstimate.formatted(.byteCount(style: .file))). Switching download modes may restart the transfer.")
            }
    }

    @ViewBuilder
    private var controls: some View {
        if let version = downloads.newerInstalledVersion(for: pack) {
            Label("Newer edition installed (\(version))", systemImage: "checkmark.circle")
        } else {
            switch downloads.status(for: pack) {
            case let .downloading(fraction):
                let label = downloads.allowsCellular(for: pack) ? "Downloading · cellular allowed" : "Downloading"
                if let fraction {
                    ProgressView(value: fraction) { Text(label) }
                } else {
                    ProgressView(label)
                }
                if let estimate = downloads.transferEstimate(for: pack) { DownloadTransferDetails(estimate: estimate) }
                Button("Pause") { downloads.pause(pack) }
            case .retrying:
                ProgressView("Waiting to retry download")
                Button("Pause") { downloads.pause(pack) }
            case .pausing:
                ProgressView("Pausing")
            case .paused:
                downloadControls("Resume download", pack: pack)
            case .verifying:
                ProgressView("Verifying archive")
            case .installed:
                Label("Installed", systemImage: "checkmark.circle")
            case let .failed(message):
                Text(message).font(.footnote).foregroundStyle(.secondary)
                downloadControls("Retry download", pack: pack)
            case nil:
                downloadControls(replacementTarget == nil ? "Download" : "Download update", pack: pack)
            }
            if downloads.canDiscardPublisherUpdate(pack) {
                Button("Discard update progress", role: .destructive) { downloads.discardPublisherUpdate(pack) }
                    .buttonStyle(.borderless)
            }
            if let host = downloads.activeMirrorHost(for: pack) {
                Text("Publisher mirror \(host)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func downloadControls(_ title: String, pack: PublishedPack) -> some View {
        if PackCatalog.bundledCopy(for: pack) != nil {
            Button("Install bundled copy") {
                Task {
                    do { try await downloads.installBundledCopy(pack) }
                    catch { bundledInstallError = error.localizedDescription }
                }
            }
            .buttonStyle(.borderless)
            .disabled(!downloads.canInstallLocalCopy(pack))
        } else {
            networkControls(title, pack: pack)
        }
    }

    private func networkControls(_ title: String, pack: PublishedPack) -> some View {
        let resumesOnCellular = downloads.resumesOnCellular(for: pack)
        return HStack {
            Button(resumesOnCellular ? "\(title) · cellular allowed" : title) {
                downloads.start(pack, replacing: replacementTarget)
            }
            .accessibilityIdentifier("pack-download-\(pack.editionKey)")
            if !downloads.hasPendingRepair(pack) {
                Menu {
                    if resumesOnCellular {
                        Button("Start over on Wi-Fi", systemImage: "wifi") {
                            downloads.start(pack, network: .wifiOnly, replacing: replacementTarget)
                        }
                    } else {
                        Button("Allow cellular data…", systemImage: "antenna.radiowaves.left.and.right") {
                            confirmingCellular = true
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Download options")
                }
            }
        }
        .buttonStyle(.borderless)
        .disabled(downloads.restoring)
    }
}
