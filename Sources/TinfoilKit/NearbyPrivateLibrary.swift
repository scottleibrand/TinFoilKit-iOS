import Foundation
import ZIMArchive

/// Resolves only app-owned, manually shareable ZIM archives. The transfer view handles rights affirmation.
@MainActor
struct NearbyPrivateLibrary {
    enum ArchiveError: LocalizedError {
        case unavailable, restricted, changed

        var errorDescription: String? {
            switch self {
            case .unavailable: "This archive is no longer available for private sharing."
            case .restricted: "This edition is restricted by the Tinfoil Kit content catalog."
            case .changed: "The installed archive changed during preparation."
            }
        }
    }

    private let library: InstalledLibrary
    private let indexing: LibraryIndexing?
    private let restrictedDigests: Set<String>

    init(library: InstalledLibrary = .standard, indexing: LibraryIndexing? = nil,
         restrictedDigests: Set<String>? = nil) {
        self.library = library
        self.indexing = indexing ?? (library === InstalledLibrary.standard ? LibraryIndexingLifecycle.shared.indexing : nil)
        self.restrictedDigests = restrictedDigests ?? Set(PackCatalog.entries.lazy
            .filter { !$0.allowsArchiveSharing }.map(\.pack.sha256))
    }

    func shareableArchives() async throws -> [InstalledArchive] {
        try await library.archives().filter(Self.isShareable)
    }

    func prepare(_ archive: InstalledArchive) async throws -> (title: String, byteCount: UInt64, digest: String, file: URL) {
        guard Self.isShareable(archive), try await library.archives().contains(archive) else {
            throw ArchiveError.unavailable
        }
        let file = await library.fileURL(for: archive.id)
        let task = Task.detached(priority: .utility) {
            try Self.digest(of: file, byteCount: archive.byteCount)
        }
        let digest = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        guard !restrictedDigests.contains(digest) else { throw ArchiveError.restricted }
        guard try await library.archives().contains(archive) else { throw ArchiveError.unavailable }
        return (Self.displayTitle(archive.title), UInt64(archive.byteCount), digest, file)
    }

    func install(from file: URL, title: String, digest: String) async throws {
        guard !restrictedDigests.contains(digest) else { throw ArchiveError.restricted }
        try await library.importReceivedNearbyArchive(from: file, title: Self.displayTitle(title), sha256: digest)
        await indexing?.refresh()
    }

    nonisolated static func displayTitle(_ value: String) -> String {
        var title = ""
        var bytes = 0
        var space = false
        for scalar in value.unicodeScalars.prefix(1024) {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                space = !title.isEmpty
                continue
            }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                continue
            default:
                break
            }
            let added = scalar.utf8.count + (space ? 1 : 0)
            guard bytes + added <= 160 else { break }
            if space {
                title.append(" ")
                space = false
            }
            title.unicodeScalars.append(scalar)
            bytes += added
        }
        return title.isEmpty ? "Imported archive" : title
    }

    private nonisolated static func isShareable(_ archive: InstalledArchive) -> Bool {
        // Older manifests used the same format for manual imports and unknown desktop copies.
        // Their eligibility depends on the same explicit rights review as a new Files import.
        archive.pack == nil && archive.receivedSHA256 == nil && archive.byteCount > 0 &&
            (archive.importOrigin == nil || archive.importOrigin == .files)
    }

    private nonisolated static func digest(of file: URL, byteCount: Int64) throws -> String {
        let folder = try file.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isDirectory == true, folder.isSymbolicLink == false,
              RegionalDownloadState.regularSize(file) == byteCount else { throw ArchiveError.changed }
        let archive = try ZIMArchive(fileURL: file)
        guard archive.entryCount > 0 else { throw ArchiveError.unavailable }
        let hash = try RegionalDownloadState.hash(file, byteCount: byteCount)
        guard RegionalDownloadState.regularSize(file) == byteCount else { throw ArchiveError.changed }
        return RegionalDownloadState.hex(hash)
    }
}
