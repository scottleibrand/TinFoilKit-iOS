import CryptoKit
import Darwin
import Foundation

/// A destination-side checkpoint. Only the verified content directory becomes the published kit.
struct PortableKitCheckpoint {
    struct Item: Codable, Sendable {
        let folder: String?
        let filename: String
        let byteCount: Int64
        let sha256: String

        var path: String { folder.map { "\($0)/\(filename)" } ?? filename }
    }

    enum Failure: LocalizedError {
        case invalidCheckpoint, insufficientStorage

        var errorDescription: String? {
            switch self {
            case .invalidCheckpoint: "The saved export checkpoint has changed. Choose a different folder to start a new copy."
            case .insufficientStorage: "Free up space in the selected location and try again."
            }
        }
    }

    private struct Target {
        let directory: URL
        let expectedReceipt: Data
        let items: [Item]
        let folders: Set<String>

        var receipt: URL { directory.appendingPathComponent("receipt.json") }
        var content: URL { directory.appendingPathComponent("content", isDirectory: true) }

        init(destination: URL, items: [Item], generated: [Item]) throws {
            try PortableKitCheckpoint.requireDirectory(destination)
            let allItems = items + generated
            let folders = Set(allItems.compactMap(\.folder))
            guard !items.isEmpty, Set(allItems.map { $0.path.lowercased() }).count == allItems.count,
                  Set(folders.map { $0.lowercased() }).count == folders.count,
                  Set(allItems.filter { $0.folder == nil }.map { $0.filename.lowercased() })
                    .isDisjoint(with: folders.map { $0.lowercased() }),
                  allItems.allSatisfy({ PortableKitCheckpoint.isComponent($0.filename) && $0.byteCount > 0 }),
                  folders.allSatisfy(PortableKitCheckpoint.isComponent) else { throw Failure.invalidCheckpoint }
            self.items = allItems
            self.folders = folders
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            // Changes to generated instructions must not invalidate previously copied publisher files.
            let receipt = try encoder.encode(items.sorted { $0.path < $1.path })
            expectedReceipt = receipt
            let key = SHA256.hash(data: receipt).map { String(format: "%02x", $0) }.joined()
            directory = destination.appendingPathComponent(".tinfoilkit-portable-\(key)", isDirectory: true)
        }

        func inspect() throws -> Layout? {
            let siblings = try FileManager.default.contentsOfDirectory(atPath: directory.deletingLastPathComponent().path)
            guard siblings.contains(where: { $0.lowercased() == directory.lastPathComponent }) else { return nil }
            let names = try PortableKitCheckpoint.verifyReceipt(receipt, in: directory, expected: expectedReceipt)
            return try names.contains("content") ? PortableKitCheckpoint.checkContent(content, items: items) : Layout()
        }
    }

    private struct Layout {
        var complete: Set<String> = []
        var partial: [URL] = []
    }

    private let target: Target
    let missing: Set<String>
    var content: URL { target.content }

    static func review(destination: URL, items: [Item], generated: [Item]) throws -> PortableKitExport.Review {
        let target = try Target(destination: destination, items: items, generated: generated)
        let layout = try target.inspect() ?? Layout()
        let total = try byteCount(of: target.items)
        let remaining = try byteCount(of: target.items.filter { !layout.complete.contains($0.path) })
        let partial = layout.partial.reduce(into: Int64(0)) { result, file in
            // A sparse or hard-linked file may reclaim fewer bytes than its logical length.
            var info = stat()
            guard lstat(file.path, &info) == 0, info.st_nlink == 1,
                  let allocated = (try? file.resourceValues(forKeys: [.fileAllocatedSizeKey]))?.fileAllocatedSize
            else { return }
            let reclaimable = min(Int64(max(0, allocated)), Int64(max(0, info.st_size)))
            result += min(Int64.max - result, reclaimable)
        }
        return PortableKitExport.Review(totalBytes: total, remainingBytes: remaining,
                                        availableBytes: try availableBytes(at: destination), reclaimableBytes: partial)
    }

    init(destination: URL, items: [Item], generated: [Item] = []) throws {
        let files = FileManager.default
        let target = try Target(destination: destination, items: items, generated: generated)
        self.target = target
        let existing = try target.inspect()
        if existing == nil {
            try files.createDirectory(at: target.directory, withIntermediateDirectories: false)
            do {
                try target.expectedReceipt.write(to: target.receipt, options: .withoutOverwriting)
            } catch {
                _ = unlink(target.receipt.path)
                _ = rmdir(target.directory.path)
                throw error
            }
            try Self.verifyReceipt(target.receipt, in: target.directory, expected: target.expectedReceipt)
        }
        try Self.ensureDirectory(target.content)
        let layout = try existing ?? Self.checkContent(target.content, items: target.items)
        let bytesNeeded = try Self.byteCount(of: target.items.filter { !layout.complete.contains($0.path) })
        for partial in layout.partial { try Self.removeFile(partial) }
        if let available = try Self.availableBytes(at: destination), available < bytesNeeded {
            throw Failure.insufficientStorage
        }
        for name in target.folders {
            try Self.ensureDirectory(target.content.appendingPathComponent(name, isDirectory: true))
        }
        missing = Set(target.items.map(\.path)).subtracting(layout.complete)
    }

    func removeDamagedFile(_ file: URL) throws {
        let path = file.standardizedFileURL.path
        guard let item = target.items.first(where: { content.appendingPathComponent($0.path).standardizedFileURL.path == path })
        else { throw Failure.invalidCheckpoint }
        try Self.verifyReceipt(target.receipt, in: target.directory, expected: target.expectedReceipt)
        try Self.requireDirectory(content)
        if let folder = item.folder {
            try Self.requireDirectory(content.appendingPathComponent(folder, isDirectory: true))
        }
        try Self.removeFile(file)
    }

    func publish(in destination: URL) throws -> URL {
        guard destination.standardizedFileURL.path == target.directory.deletingLastPathComponent().standardizedFileURL.path else {
            throw Failure.invalidCheckpoint
        }
        try Self.verifyReceipt(target.receipt, in: target.directory, expected: target.expectedReceipt)
        let layout = try Self.checkContent(content, items: target.items)
        guard layout.complete.count == target.items.count else { throw Failure.invalidCheckpoint }
        let files = FileManager.default
        let name = "Tinfoil Kit Offline Kit"
        let occupied = Set(try files.contentsOfDirectory(atPath: destination.path).map { $0.lowercased() })
        var candidate = name
        var suffix = 2
        while occupied.contains(candidate.lowercased()) {
            candidate = "\(name) \(suffix)"
            suffix += 1
        }
        let ready = destination.appendingPathComponent(candidate, isDirectory: true)
        try Task.checkCancellation()
        try files.moveItem(at: content, to: ready)
        _ = unlink(target.receipt.path)
        _ = rmdir(target.directory.path)
        return ready
    }

    @discardableResult
    private static func verifyReceipt(_ receipt: URL, in directory: URL, expected: Data) throws -> Set<String> {
        try requireDirectory(directory)
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        guard names.isSubset(of: ["receipt.json", "content"]),
              RegionalDownloadState.regularSize(receipt) == Int64(expected.count),
              let input = try? FileHandle(forReadingFrom: receipt) else { throw Failure.invalidCheckpoint }
        defer { try? input.close() }
        guard try input.read(upToCount: expected.count + 1) == expected else { throw Failure.invalidCheckpoint }
        return names
    }

    private static func checkContent(_ content: URL, items: [Item]) throws -> Layout {
        let groups = Dictionary(grouping: items, by: \.folder)
        var layout = Layout()
        func check(_ folder: URL, group: String?) throws {
            try requireDirectory(folder)
            let expected = Dictionary(uniqueKeysWithValues: (groups[group] ?? []).map { ($0.filename, $0) })
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                let file = folder.appendingPathComponent(name)
                if group == nil, groups[name] != nil {
                    try check(file, group: name)
                } else {
                    guard let item = expected[name], let size = RegionalDownloadState.regularSize(file)
                    else { throw Failure.invalidCheckpoint }
                    if size == item.byteCount {
                        layout.complete.insert(item.path)
                    } else {
                        layout.partial.append(file)
                    }
                }
            }
        }
        try check(content, group: nil)
        return layout
    }

    private static func byteCount(of items: [Item]) throws -> Int64 {
        try items.reduce(Int64(0)) { total, item in
            let (sum, overflow) = total.addingReportingOverflow(item.byteCount)
            guard !overflow else { throw Failure.insufficientStorage }
            return sum
        }
    }

    private static func availableBytes(at destination: URL) throws -> Int64? {
        try destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage.map { max(0, $0) }
    }

    private static func ensureDirectory(_ directory: URL) throws {
        let files = FileManager.default
        let parent = directory.deletingLastPathComponent()
        if !files.fileExists(atPath: directory.path),
           try !files.contentsOfDirectory(atPath: parent.path).contains(directory.lastPathComponent) {
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        try requireDirectory(directory)
    }

    private static func requireDirectory(_ directory: URL) throws {
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else { throw Failure.invalidCheckpoint }
    }

    private static func removeFile(_ file: URL) throws {
        guard unlink(file.path) == 0 || errno == ENOENT else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func isComponent(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\")
    }
}
