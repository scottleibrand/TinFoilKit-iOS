import SwiftUI
import ZIMArchive

struct ActiveDownloadsBanner: View {
    @ObservedObject var packs: PackDownloads
    @ObservedObject private var model = OfflineModelStore.shared
    @State private var showingDownloads = false

    private var activity: [(title: String, progress: DownloadProgress)] {
        var result = packs.trackedDownloads.compactMap { pack, status in
            status.downloadProgress.map { (title: pack.title, progress: $0) }
        }
        if let progress = model.status.downloadProgress(byteCount: model.artifact.download.byteCount) {
            result.append((model.artifact.name, progress))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            banner
        }
        .sheet(isPresented: $showingDownloads) {
            NavigationStack {
                DownloadsList(packs: packs, model: model) { showingDownloads = false }
            }
        }
    }

    @ViewBuilder
    private var banner: some View {
        let activity = activity
        if let first = activity.first {
            let count = activity.count
            Button {
                showingDownloads = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                    VStack(alignment: .leading, spacing: 4) {
                        if count == 1 {
                            Text(first.title).lineLimit(1)
                            if case let .receiving(fraction?) = first.progress {
                                ProgressView(value: fraction)
                            } else {
                                Text(first.progress.label).font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("\(count) downloads in progress")
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(count == 1 ? first.title : "\(count) downloads in progress")
            .accessibilityValue(count == 1 ? first.progress.accessibilityValue : "")
            .accessibilityHint("Opens downloads")
            .accessibilityIdentifier("active-downloads-banner")
            .frame(maxWidth: .infinity)
            .background(.regularMaterial)
        }
    }
}

private struct DownloadsList: View {
    @ObservedObject var packs: PackDownloads
    @ObservedObject var model: OfflineModelStore
    let done: () -> Void

    var body: some View {
        let tracked = packs.trackedDownloads
        List {
            if !tracked.isEmpty {
                Section("Library") {
                    ForEach(tracked, id: \.pack.editionKey) { pack, _ in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(pack.title).font(.headline)
                            Text(pack.version).font(.caption).foregroundStyle(.secondary)
                            PackDownloadControls(downloads: packs, pack: pack)
                        }
                    }
                }
            }
            if DownloadedLanguageModel.isSupported {
                Section("Ask") {
                    NavigationLink {
                        OfflineModelDownloadView(store: model, removalDisabled: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.artifact.name)
                            if let progress = model.status.downloadProgress(byteCount: model.artifact.download.byteCount) {
                                Text(progress.accessibilityValue).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if tracked.isEmpty, !DownloadedLanguageModel.isSupported {
                Text("No downloads in progress.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done", action: done) }
    }
}

private enum DownloadProgress {
    case receiving(Double?), retrying, pausing, verifying

    var label: String {
        switch self {
        case .receiving: "Downloading"
        case .retrying: "Waiting to retry"
        case .pausing: "Pausing"
        case .verifying: "Verifying"
        }
    }

    var accessibilityValue: String {
        if case let .receiving(fraction?) = self { return fraction.formatted(.percent.precision(.fractionLength(0))) }
        return label
    }
}

private extension PackDownloads.Status {
    var downloadProgress: DownloadProgress? {
        switch self {
        case let .downloading(fraction): .receiving(fraction)
        case .retrying: .retrying
        case .pausing: .pausing
        case .verifying: .verifying
        case .paused, .installed, .failed: nil
        }
    }
}

private extension OfflineModelStore.Status {
    func downloadProgress(byteCount: Int64) -> DownloadProgress? {
        switch self {
        case let .downloading(bytes): .receiving(Double(bytes) / Double(byteCount))
        case .pausing: .pausing
        case .verifying: .verifying
        case .available, .paused, .installed, .failed: nil
        }
    }
}
