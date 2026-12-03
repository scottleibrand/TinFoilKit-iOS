import SwiftUI
import ZIMArchive

struct ActiveDownloadsBanner: View {
    @ObservedObject var packs: PackDownloads
    @ObservedObject var areaDownload: MapAreaDownload
    @ObservedObject private var model = OfflineModelStore.shared
    @ObservedObject private var region = RegionalDownloadController.shared
    @State private var showingDownloads = false

    private var activity: [(title: String, progress: DownloadProgress)] {
        var result = packs.trackedDownloads.compactMap { pack, status in
            status.downloadProgress.map { (title: pack.title, progress: $0) }
        }
        if let progress = model.status.downloadProgress(byteCount: model.artifact.download.byteCount) {
            result.append((model.artifact.name, progress))
        }
        if let title = region.activityTitle, let progress = region.downloadProgress {
            result.append((title, progress))
        }
        let areaProgress = areaDownload.downloadProgress
        if let areaProgress, case .receiving = areaProgress {
            result.append(("Offline map area", areaProgress))
        } else if result.isEmpty {
            if region.activityTitle == nil, let pending = region.pending {
                result.append((pending.manifest.region, pending.started ? .paused : .prepared))
            } else if let areaProgress {
                result.append(("Offline map area", areaProgress))
            }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            banner
        }
        .sheet(isPresented: $showingDownloads) {
            NavigationStack {
                DownloadsList(packs: packs, model: model, region: region, areaDownload: areaDownload) {
                    showingDownloads = false
                }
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
    @ObservedObject var region: RegionalDownloadController
    @ObservedObject var areaDownload: MapAreaDownload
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
            regionalDownload
            if let selection = areaDownload.selection {
                Section("Offline map area") {
                    MapAreaDownloadControls(download: areaDownload, selection: selection, inGlobalDownloads: true)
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
                            if let estimate = model.transferEstimate { DownloadTransferDetails(estimate: estimate) }
                        }
                    }
                }
            }
            if tracked.isEmpty, !DownloadedLanguageModel.isSupported, region.pending == nil, !region.isRunning,
               areaDownload.selection == nil {
                Text("No downloads in progress.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done", action: done) }
    }

    @ViewBuilder
    private var regionalDownload: some View {
        if let title = region.activityTitle ?? region.pending?.manifest.region {
            Section("Map and directions") {
                LabeledContent("Region", value: title)
                if let progress = region.downloadProgress {
                    if case let .receiving(fraction?) = progress {
                        ProgressView(value: fraction) { Text(progress.label) }
                    } else {
                        Text(progress.label).foregroundStyle(.secondary)
                    }
                }
                if let estimate = region.transferEstimate { DownloadTransferDetails(estimate: estimate) }
                if let pending = region.pending {
                    LabeledContent("Download size", value: pending.manifest.assets.downloadByteCount.formatted(.byteCount(style: .file)))
                    LabeledContent("Network", value: pending.cellular ? "Wi-Fi and cellular" : "Wi-Fi only")
                    if !region.isRunning {
                        Button(pending.started ? "Resume regional download" : "Download and install", action: region.resume)
                            .accessibilityIdentifier("global-resume-region")
                    }
                }
                if region.canPause {
                    Button(region.pending == nil ? "Cancel review" : "Pause regional download",
                           role: .cancel, action: region.pause)
                        .accessibilityIdentifier("global-pause-region")
                }
                if let error = region.error {
                    Text(error).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct DownloadTransferDetails: View {
    let estimate: DownloadTransferEstimate

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(estimate.receivedBytes.formatted(.byteCount(style: .file))) of \(estimate.totalBytes.formatted(.byteCount(style: .file)))")
                .accessibilityIdentifier("download-byte-progress")
            if let rate = estimate.bytesPerSecond, rate >= 1, rate < Double(Int64.max) {
                TimelineView(.periodic(from: .now, by: 3)) { _ in
                    if estimate.isFresh() {
                        let speed = Int64(rate).formatted(.byteCount(style: .file))
                        if let remaining = estimate.remainingSeconds, remaining <= 365 * 86_400 {
                            let time = Duration.seconds(max(1, remaining.rounded(.up))).formatted(
                                .units(allowed: [.days, .hours, .minutes, .seconds],
                                       width: .abbreviated, maximumUnitCount: 2)
                            )
                            Text("\(speed)/s · About \(time) remaining")
                                .accessibilityIdentifier("download-time-estimate")
                        } else {
                            Text("\(speed)/s")
                        }
                    }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

private enum DownloadProgress {
    case receiving(Double?), retrying, pausing, verifying, checking, paused, interrupted, prepared

    var label: String {
        switch self {
        case .receiving: "Downloading"
        case .retrying: "Waiting to retry"
        case .pausing: "Pausing"
        case .verifying: "Verifying"
        case .checking: "Checking manifest"
        case .paused: "Paused"
        case .interrupted: "Interrupted"
        case .prepared: "Ready to download"
        }
    }

    var accessibilityValue: String {
        if case let .receiving(fraction?) = self { return fraction.formatted(.percent.precision(.fractionLength(0))) }
        return label
    }
}

private extension MapAreaDownload {
    var downloadProgress: DownloadProgress? {
        guard let selection else { return nil }
        switch status {
        case let .saving(completed): return .receiving(Double(completed) / Double(selection.tileCount))
        case .paused: return .paused
        case .incomplete: return .interrupted
        case .saved, nil: return nil
        }
    }
}

private extension RegionalDownloadController {
    var downloadProgress: DownloadProgress? {
        switch phase {
        case .reviewing: .checking
        case .downloading: .receiving(fraction)
        case .installing: .verifying
        case .pausing: .pausing
        case .idle, .discarding: nil
        }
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
