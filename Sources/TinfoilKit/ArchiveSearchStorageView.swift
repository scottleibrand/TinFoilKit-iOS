import SwiftUI
import ZIMArchive

struct ArchiveSearchStorageView: View {
    @ObservedObject var indexing: LibraryIndexing
    @State private var pendingSwitch: InstalledArchive?
    @State private var issue: String?

    var body: some View {
        List {
            Section {
                let total = indexing.indexStorageBytes.values.reduce(Int64(0), +)
                LabeledContent("Search indexes", value: total.formatted(.byteCount(style: .file)))
            } footer: {
                Text("Full-text indexes let Library search article and PDF text and let Ask quote it. Title search uses the archive’s embedded article titles. You can still browse PDF documents.")
            }
            if indexing.archives.isEmpty {
                Text("No archives installed.").foregroundStyle(.secondary)
            }
            ForEach(indexing.archives) { archive in
                archiveSection(archive)
            }
        }
        .navigationTitle("Library search storage")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this archive's text index?", isPresented: Binding(
            get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }
        ), titleVisibility: .visible, presenting: pendingSwitch) { archive in
            Button("Switch to titles only", role: .destructive) { setMode(.titlesOnly, for: archive) }
        } message: { archive in
            Text("This frees the search index storage used by \(archive.title). The installed archive stays available for reading.")
        }
        .alert("Search storage", isPresented: Binding(
            get: { issue != nil }, set: { if !$0 { issue = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(issue ?? "") }
    }

    private func archiveSection(_ archive: InstalledArchive) -> some View {
        let id = archive.id
        let key = archive.pack?.editionKey ?? id.uuidString
        let bytes = indexing.indexStorageBytes[id, default: 0]
        let titlesOnly = indexing.searchModes[id] == .titlesOnly
        return Section(archive.title) {
            LabeledContent("Index size", value: bytes.formatted(.byteCount(style: .file)))
            if indexing.changingSearchMode == id {
                ProgressView("Changing search mode")
            } else if titlesOnly {
                Label("Title search only", systemImage: "text.magnifyingglass")
                if bytes > 0 {
                    Button("Remove remaining index files") { pendingSwitch = archive }
                        .disabled(indexing.changingSearchMode != nil)
                }
                Button("Build full-text index", systemImage: "text.page.badge.magnifyingglass") {
                    setMode(.fullText, for: archive)
                }
                .accessibilityIdentifier("archive-search-full-\(key)")
                .disabled(indexing.changingSearchMode != nil)
            } else {
                if let progress = indexing.progress, progress.id == id {
                    ProgressView(value: progress.fraction) { Text("Indexing full text") }
                } else {
                    Label("Full-text search", systemImage: "text.magnifyingglass")
                }
                Button("Use titles only", systemImage: "trash") { pendingSwitch = archive }
                    .accessibilityIdentifier("archive-search-titles-\(key)")
                    .disabled(indexing.changingSearchMode != nil)
            }
            if let error = indexing.errors[id] {
                Text(error).foregroundStyle(.secondary)
            }
        }
    }

    private func setMode(_ mode: ArchiveSearchMode, for archive: InstalledArchive) {
        pendingSwitch = nil
        Task {
            do { try await indexing.setSearchMode(mode, for: archive.id) }
            catch { issue = error.localizedDescription }
        }
    }
}
