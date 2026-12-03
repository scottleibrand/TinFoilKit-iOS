import CryptoKit
import Darwin
import Foundation

enum ExportReadback {
    struct ChecksumMismatch: LocalizedError {
        let file: URL
        var filename: String { file.lastPathComponent }

        var errorDescription: String? {
            "The saved copy of \(filename) did not match its checksum. Try another destination."
        }
    }

    static func verify(_ file: URL, byteCount: Int64, sha256: String, advance: (Int) -> Void) throws {
        try Task.checkCancellation()
        let mismatch = ChecksumMismatch(file: file)
        guard RegionalDownloadState.regularSize(file) == byteCount else { throw mismatch }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        // Files providers may ignore this hint. Always check the bytes read from the destination.
        _ = fcntl(input.fileDescriptor, F_NOCACHE, 1)
        var remaining = byteCount
        var digest = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            guard let chunk = try input.read(upToCount: Int(min(remaining, 1024 * 1024))),
                  !chunk.isEmpty else { throw mismatch }
            remaining -= Int64(chunk.count)
            digest.update(data: chunk)
            advance(chunk.count)
        }
        try Task.checkCancellation()
        guard try input.read(upToCount: 1)?.isEmpty != false,
              RegionalDownloadState.hex(digest) == sha256 else { throw mismatch }
    }
}
