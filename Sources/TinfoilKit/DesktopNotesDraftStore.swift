import Darwin
import Foundation

struct DesktopNotesDraftStore: Sendable {
    struct Draft: Codable, Identifiable, Sendable {
        let id: String
        let kitName: String
        let base: DesktopKitConnection.SharedNotes
        let text: String
    }

    private static let lock = NSLock()
    private static let maximumDrafts = 16
    private static let maximumScannedEntries = 256
    private static let maximumDraftBytes = 2_004_096
    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("DesktopNotesDrafts",
                                                                                 isDirectory: true)) {
        self.directory = directory
    }

    func drafts() throws -> [Draft] {
        try Self.lock.withLock {
            var drafts: [Draft] = []
            for file in try storedFiles() {
                if let draft = try? read(file, id: file.deletingPathExtension().lastPathComponent) {
                    drafts.append(draft)
                    if drafts.count == Self.maximumDrafts { break }
                }
            }
            return drafts.sorted { first, second in
                switch first.kitName.localizedStandardCompare(second.kitName) {
                case .orderedSame: return first.id < second.id
                case .orderedAscending: return true
                case .orderedDescending: return false
                }
            }
        }
    }

    func load(id: String) throws -> Draft? {
        try Self.lock.withLock {
            let file = try fileURL(for: id)
            guard try directoryExists() else { return nil }
            return try read(file, id: id)
        }
    }

    func save(_ draft: Draft) throws {
        try Self.lock.withLock {
            let destination = try fileURL(for: draft.id)
            try Self.validate(draft)
            let bytes = try JSONEncoder().encode(draft)
            guard bytes.count <= Self.maximumDraftBytes else { throw StoreError.invalidDraft }
            if try directoryExists() {
                if try read(destination, id: draft.id) == nil {
                    guard try storedFiles().count < Self.maximumDrafts else { throw StoreError.full }
                }
            } else {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            #if os(iOS)
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try bytes.write(to: destination, options: [.atomic, .completeFileProtection])
            #else
            try bytes.write(to: destination, options: .atomic)
            #endif
        }
    }

    func remove(id: String) throws {
        try Self.lock.withLock {
            let file = try fileURL(for: id)
            guard try directoryExists(),
                  let attributes = try attributes(of: file) else { return }
            guard attributes[.type] as? FileAttributeType == .typeRegular else { throw StoreError.invalidDraft }
            try FileManager.default.removeItem(at: file)
        }
    }

    private func read(_ file: URL, id: String) throws -> Draft? {
        // Open without resolving symlinks or blocking on an unexpected named pipe.
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        if descriptor == -1 {
            let failure = errno
            if failure == ENOENT { return nil }
            if failure == ELOOP { throw StoreError.invalidDraft }
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0,
              attributes.st_mode & S_IFMT == S_IFREG,
              (1...Int64(Self.maximumDraftBytes)).contains(attributes.st_size),
              let data = try handle.read(upToCount: Self.maximumDraftBytes + 1),
              data.count == attributes.st_size,
              let draft = try? JSONDecoder().decode(Draft.self, from: data),
              draft.id == id else { throw StoreError.invalidDraft }
        try Self.validate(draft)
        return draft
    }

    private func storedFiles() throws -> [URL] {
        guard try directoryExists() else { return [] }
        guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        else { throw StoreError.invalidStorage }
        var files: [URL] = []
        for (index, entry) in entries.enumerated() {
            guard index < Self.maximumScannedEntries else { throw StoreError.invalidStorage }
            guard let file = entry as? URL, file.pathExtension == "json",
                  Self.validID(file.deletingPathExtension().lastPathComponent) else { continue }
            files.append(file)
        }
        return files
    }

    private func directoryExists() throws -> Bool {
        guard directory.isFileURL else { throw StoreError.invalidStorage }
        guard let attributes = try attributes(of: directory) else { return false }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw StoreError.invalidStorage }
        return true
    }

    private func attributes(of file: URL) throws -> [FileAttributeKey: Any]? {
        do {
            return try FileManager.default.attributesOfItem(atPath: file.path)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func fileURL(for id: String) throws -> URL {
        guard Self.validID(id) else { throw StoreError.invalidDraft }
        return directory.appendingPathComponent(id).appendingPathExtension("json")
    }

    private static func validID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func validate(_ draft: Draft) throws {
        let name = draft.kitName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, draft.kitName.utf8.count <= 240 else { throw StoreError.invalidDraft }
        _ = try DesktopKitConnection.SharedNotes(response: JSONEncoder().encode(draft.base))
        _ = try draft.base.saveBody(text: draft.text)
    }

    private enum StoreError: LocalizedError {
        case invalidDraft, invalidStorage, full

        var errorDescription: String? {
            switch self {
            case .invalidDraft: "The desktop notes draft could not be verified."
            case .invalidStorage: "The saved desktop notes drafts could not be read."
            case .full: "Remove an existing desktop notes draft before saving one for another kit."
            }
        }
    }
}
