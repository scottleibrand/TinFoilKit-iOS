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

    private let directory: URL
    private let receipt: URL
    let content: URL
    private let expectedReceipt: Data
    private let items: [Item]
    let missing: Set<String>

    init(destination: URL, items: [Item], generated: [Item] = []) throws {
        let files = FileManager.default
        try Self.requireDirectory(destination)
        let allItems = items + generated
        let directories = Set(allItems.compactMap(\.folder))
        guard !items.isEmpty, Set(allItems.map { $0.path.lowercased() }).count == allItems.count,
              Set(directories.map { $0.lowercased() }).count == directories.count,
              Set(allItems.filter { $0.folder == nil }.map { $0.filename.lowercased() })
                .isDisjoint(with: directories.map { $0.lowercased() }),
              allItems.allSatisfy({ Self.isComponent($0.filename) && $0.byteCount > 0 }),
              directories.allSatisfy(Self.isComponent) else { throw Failure.invalidCheckpoint }
        self.items = allItems
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Changes to generated instructions must not invalidate previously copied publisher files.
        let expectedReceipt = try encoder.encode(items.sorted { $0.path < $1.path })
        self.expectedReceipt = expectedReceipt
        let key = SHA256.hash(data: expectedReceipt).map { String(format: "%02x", $0) }.joined()
        let name = ".tinfoilkit-portable-\(key)"
        directory = destination.appendingPathComponent(name, isDirectory: true)
        receipt = directory.appendingPathComponent("receipt.json")
        content = directory.appendingPathComponent("content", isDirectory: true)

        if try !files.contentsOfDirectory(atPath: destination.path).contains(where: { $0.lowercased() == name }) {
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                try expectedReceipt.write(to: receipt, options: .withoutOverwriting)
            } catch {
                _ = unlink(receipt.path)
                _ = rmdir(directory.path)
                throw error
            }
        }
        try Self.verifyReceipt(receipt, in: directory, expected: expectedReceipt)
        try Self.ensureDirectory(content)
        let layout = try Self.checkContent(content, items: allItems)
        var bytesNeeded: Int64 = 0
        for item in allItems where !layout.complete.contains(item.path) {
            let (sum, overflow) = bytesNeeded.addingReportingOverflow(item.byteCount)
            guard !overflow else { throw Failure.insufficientStorage }
            bytesNeeded = sum
        }
        for partial in layout.partial { try Self.removeFile(partial) }
        if let available = try destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, available < bytesNeeded {
            throw Failure.insufficientStorage
        }
        for name in directories {
            try Self.ensureDirectory(content.appendingPathComponent(name, isDirectory: true))
        }
        missing = Set(allItems.map(\.path)).subtracting(layout.complete)
    }

    func removeDamagedFile(_ file: URL) throws {
        let path = file.standardizedFileURL.path
        guard let item = items.first(where: { content.appendingPathComponent($0.path).standardizedFileURL.path == path })
        else { throw Failure.invalidCheckpoint }
        try Self.verifyReceipt(receipt, in: directory, expected: expectedReceipt)
        try Self.requireDirectory(content)
        if let folder = item.folder {
            try Self.requireDirectory(content.appendingPathComponent(folder, isDirectory: true))
        }
        try Self.removeFile(file)
    }

    func publish(in destination: URL) throws -> URL {
        guard destination.standardizedFileURL.path == directory.deletingLastPathComponent().standardizedFileURL.path else {
            throw Failure.invalidCheckpoint
        }
        try Self.verifyReceipt(receipt, in: directory, expected: expectedReceipt)
        let layout = try Self.checkContent(content, items: items)
        guard layout.complete.count == items.count else { throw Failure.invalidCheckpoint }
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
        _ = unlink(receipt.path)
        _ = rmdir(directory.path)
        return ready
    }

    private static func verifyReceipt(_ receipt: URL, in directory: URL, expected: Data) throws {
        try requireDirectory(directory)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        guard Set(names).isSubset(of: ["receipt.json", "content"]),
              RegionalDownloadState.regularSize(receipt) == Int64(expected.count),
              let input = try? FileHandle(forReadingFrom: receipt) else { throw Failure.invalidCheckpoint }
        defer { try? input.close() }
        guard try input.read(upToCount: expected.count + 1) == expected else { throw Failure.invalidCheckpoint }
    }

    private static func checkContent(_ content: URL, items: [Item]) throws -> (complete: Set<String>, partial: [URL]) {
        let groups = Dictionary(grouping: items, by: \.folder)
        var complete: Set<String> = []
        var partial: [URL] = []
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
                        complete.insert(item.path)
                    } else {
                        partial.append(file)
                    }
                }
            }
        }
        try check(content, group: nil)
        return (complete, partial)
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
