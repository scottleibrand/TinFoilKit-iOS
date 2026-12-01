import Foundation
import ZIMArchive

final class ArchiveMediaFile: Sendable {
    static let maximumBytes = 256 * 1024 * 1024
    let url: URL
    let mimeType: String
    let byteCount: Int

    private init(url: URL, mimeType: String, byteCount: Int) {
        self.url = url
        self.mimeType = mimeType
        self.byteCount = byteCount
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    static func supportsMIMEType(_ mimeType: String) -> Bool {
        let type = mimeType.lowercased()
        return type.hasPrefix("audio/") || type.hasPrefix("video/")
    }

    static func stage(from archive: ZIMArchive, path: String, mimeType: String) throws -> ArchiveMediaFile? {
        try Task.checkCancellation()
        let directory = URL.temporaryDirectory
        let capacity = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let available = capacity.volumeAvailableCapacityForImportantUsage ?? Int64(maximumBytes)
        guard available > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
        let limit = min(UInt64(available), UInt64(maximumBytes))
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("tfkmedia")
        let files = FileManager.default
        guard files.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var kept = false
        defer { if !kept { try? files.removeItem(at: url) } }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        guard try archive.extractCompressedMedia(at: path, to: file.fileDescriptor, maximumBytes: limit) else {
            return nil
        }
        let size = try file.offset()
        try file.close()
        try Task.checkCancellation()
        guard size > 0, size <= limit else { throw CocoaError(.fileReadCorruptFile) }
        kept = true
        return ArchiveMediaFile(url: url, mimeType: mimeType, byteCount: Int(size))
    }

    func bytes(offset: Int, count: Int) throws -> Data {
        try Task.checkCancellation()
        guard offset >= 0, count > 0, count <= 256 * 1024, offset <= byteCount - count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(offset))
        guard let result = try input.read(upToCount: count), result.count == count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result
    }
}
