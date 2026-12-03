import Combine
import Foundation

struct OfflineModelArtifact: Sendable {
    static let gemma = OfflineModelArtifact(
        name: "Gemma 4 E2B",
        download: RegionalBundleManifest.Asset(
            filename: "gemma-4-E2B-it.litertlm",
            url: URL(string: "https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/6e5c4f1e395deb959c494953478fa5cec4b8008f/gemma-4-E2B-it.litertlm")!,
            byteCount: 2_588_147_712,
            sha256: "181938105e0eefd105961417e8da75903eacda102c4fce9ce90f50b97139a63c"
        ),
        modelCard: URL(string: "https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/blob/6e5c4f1e395deb959c494953478fa5cec4b8008f/README.md")!
    )

    let name: String
    let download: RegionalBundleManifest.Asset
    let modelCard: URL
}

@MainActor
final class OfflineModelStore: ObservableObject {
    enum Status: Equatable {
        case available
        case downloading(Int64)
        case pausing
        case paused
        case verifying
        case installed
        case failed(String)
    }

    private enum RepairError: LocalizedError {
        case unavailable

        var errorDescription: String? {
            "There is no installed model available to repair. Finish any active model download and try again."
        }
    }

    static let shared = OfflineModelStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("OfflineModel", isDirectory: true)
    )

    @Published private(set) var installedURL: URL?
    @Published private(set) var status: Status
    @Published private(set) var transferEstimate: DownloadTransferEstimate?
    let artifact: OfflineModelArtifact

    private let files: OfflineModelFiles
    private var operation: Task<Void, Never>?
    private var transferID: UUID?
    private var transferMeter = DownloadTransferMeter()
    private var lastProgressAt: TimeInterval = 0
    private var estimatePublishedAt: TimeInterval = 0

    init(directory: URL, artifact: OfflineModelArtifact = .gemma) {
        self.artifact = artifact
        let files = OfflineModelFiles(directory: directory, artifact: artifact)
        self.files = files
        let installed = files.verifiedInstalledURL()
        installedURL = installed
        status = if installed != nil { .installed } else { files.hasPartial ? .paused : .available }
    }

    var hasPartialDownload: Bool { files.hasPartial }
    var hasInstalledModelFiles: Bool { files.hasInstalledFiles }
    var canRepairInstalledModel: Bool { operation == nil && files.hasInstalledFiles }

    var activeDownloadStorageBytes: Int64 {
        let total = artifact.download.byteCount
        switch status {
        case let .downloading(received): return total - min(total, max(0, received))
        case .pausing: return total
        case .available, .paused, .verifying, .installed, .failed: return 0
        }
    }

    func verifyInstalledModel(checksums: Bool) async throws {
        let verification = Task.detached(priority: .utility) { [files] in
            try files.verifyInstalled(checksums: checksums)
        }
        try await withTaskCancellationHandler {
            try await verification.value
        } onCancel: {
            verification.cancel()
        }
    }

    func repairInstalledModel() throws {
        guard canRepairInstalledModel else { throw RepairError.unavailable }
        try files.invalidateInstalledReceipt()
        installedURL = nil
        download()
    }

    func download(cellular: Bool = false) {
        guard operation == nil, installedURL == nil else { return }
        let id = UUID()
        transferID = id
        status = .downloading(0)
        transferEstimate = nil
        transferMeter = DownloadTransferMeter()
        lastProgressAt = 0
        estimatePublishedAt = 0
        operation = Task { [weak self, files] in
            do {
                let url = try await files.install(cellular: cellular) { [weak self] progress in
                    let now = DownloadTransferMeter.now
                    Task { @MainActor in self?.report(progress, for: id, at: now) }
                }
                self?.installedURL = url
                self?.status = .installed
            } catch is CancellationError {
                self?.status = files.hasPartial ? .paused : .available
            } catch {
                self?.status = .failed(error.localizedDescription)
            }
            self?.transferID = nil
            self?.transferEstimate = nil
            self?.operation = nil
        }
    }

    func pause() {
        guard case .downloading = status else { return }
        status = .pausing
        transferEstimate = nil
        operation?.cancel()
    }

    func discardPartialDownload() {
        guard operation == nil, installedURL == nil else { return }
        do {
            try files.discardPartialDownload()
            status = .available
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func remove() {
        guard operation == nil, installedURL != nil else { return }
        do {
            try files.removeInstalledModel()
            installedURL = nil
            status = .available
        } catch {
            installedURL = files.verifiedInstalledURL()
            status = .failed(error.localizedDescription)
        }
    }

    private func report(_ progress: OfflineModelFiles.Progress, for id: UUID, at now: TimeInterval) {
        guard transferID == id, case .downloading = status else { return }
        switch progress {
        case .downloading(let bytes, let network):
            guard now >= lastProgressAt else { return }
            lastProgressAt = now
            let total = artifact.download.byteCount
            if network { transferMeter.record(receivedBytes: bytes, totalBytes: total, at: now) }
            let measured = network ? transferMeter.estimate : nil
            let estimate = measured ?? DownloadTransferEstimate(
                receivedBytes: bytes, totalBytes: total, bytesPerSecond: nil, measuredAt: now
            )
            if transferEstimate == nil || now - estimatePublishedAt >= 1
                || estimate.receivedBytes < (transferEstimate?.receivedBytes ?? 0) {
                transferEstimate = estimate
                estimatePublishedAt = now
            }
            if status != .downloading(bytes) { status = .downloading(bytes) }
        case .verifying:
            status = .verifying
            transferEstimate = nil
        }
    }
}

struct OfflineModelFiles: Sendable {
    enum Progress: Sendable {
        case downloading(Int64, network: Bool)
        case verifying
    }

    private struct Receipt: Codable {
        let digest: String
        let byteCount: Int64
        let modified: Date
    }

    private enum InstallError: LocalizedError {
        case storage, checksum, invalidReceipt

        var errorDescription: String? {
            switch self {
            case .storage: "Free some device storage for the offline model and try again."
            case .checksum: "The model did not match the publisher’s checksum. Download it again."
            case .invalidReceipt: "The installed model files have changed since download. Download the model again."
            }
        }
    }

    let directory: URL
    let artifact: OfflineModelArtifact
    private var installed: URL { directory.appendingPathComponent("Installed", isDirectory: true) }
    private var staging: URL { directory.appendingPathComponent("Download", isDirectory: true) }
    private var model: URL { installed.appendingPathComponent(artifact.download.filename) }
    private var receiptFile: URL { installed.appendingPathComponent("verified.json") }

    var partial: RegionalDownloadState.Asset {
        RegionalDownloadState.Asset(
            file: staging.appendingPathComponent(artifact.download.filename),
            manifestSHA256: artifact.download.sha256,
            expected: artifact.download
        )
    }

    var hasPartial: Bool { (RegionalDownloadState.regularSize(partial.file) ?? 0) > 0 }

    func prepare() throws {
        try RegionalDownloadState(directory: directory).prepare()
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    }

    func verifiedInstalledURL() -> URL? {
        guard let size = RegionalDownloadState.regularSize(receiptFile), (1...1024).contains(size),
              let data = try? Data(contentsOf: receiptFile),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              let current = identity(of: model), receipt.digest == current.digest,
              receipt.byteCount == current.byteCount, receipt.modified == current.modified else { return nil }
        return model
    }

    func invalidateInstalledReceipt() throws { try removeIfPresent(receiptFile) }

    var hasInstalledFiles: Bool { FileManager.default.fileExists(atPath: installed.path) }

    func verifyInstalled(checksums: Bool) throws {
        try Task.checkCancellation()
        try artifact.download.validateFile(at: model)
        guard verifiedInstalledURL() != nil, let before = identity(of: model)?.modified else {
            throw InstallError.invalidReceipt
        }
        if checksums {
            let hash = try RegionalDownloadState.hash(model, byteCount: artifact.download.byteCount)
            guard identity(of: model)?.modified == before else { throw InstallError.invalidReceipt }
            guard RegionalDownloadState.hex(hash) == artifact.download.sha256 else { throw InstallError.checksum }
        }
    }

    func install(cellular: Bool, progress: @escaping @Sendable (Progress) -> Void) async throws -> URL {
        if let installed = verifiedInstalledURL() { return installed }
        try prepare()
        // An invalid or superseded installation occupies the space needed by the replacement.
        try removeInstalledModel()

        let download = partial
        if RegionalDownloadState.regularSize(download.file) != artifact.download.byteCount {
            let resume = try download.resume()
            if resume == nil { try download.reset() }
            let remaining = artifact.download.byteCount - (resume?.offset ?? 0)
            let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage
            if let available, available < remaining { throw InstallError.storage }

            progress(.downloading(resume?.offset ?? 0, network: false))
            let outcome = await RegionalBundleTransfer.receive(
                artifact.download.url, to: download.file, limit: artifact.download.byteCount,
                size: artifact.download.byteCount, cellular: cellular, resume: resume, checkpoint: download
            ) { bytes in
                progress(.downloading(bytes, network: true))
            }
            try Task.checkCancellation()
            if let error = outcome.error { throw error }
        }

        progress(.verifying)
        guard let receipt = identity(of: download.file), try download.verified(),
              identity(of: download.file)?.modified == receipt.modified else {
            try discardPartialDownload()
            throw InstallError.checksum
        }
        try Task.checkCancellation()
        try download.forgetCheckpoint()
        let marker = staging.appendingPathComponent("verified.json")
        try JSONEncoder().encode(receipt).write(to: marker, options: .atomic)
        // The model and receipt become visible together in a single rename on this volume.
        try FileManager.default.moveItem(at: staging, to: installed)
        return model
    }

    func discardPartialDownload() throws { try removeIfPresent(staging) }

    func removeInstalledModel() throws { try removeIfPresent(installed) }

    private func identity(of file: URL) -> Receipt? {
        let url = URL(fileURLWithPath: file.path)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
              values.isSymbolicLink == false, values.fileSize.map(Int64.init) == artifact.download.byteCount,
              let modified = values.contentModificationDate else { return nil }
        return Receipt(digest: artifact.download.sha256, byteCount: artifact.download.byteCount, modified: modified)
    }

    private func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {}
    }
}
