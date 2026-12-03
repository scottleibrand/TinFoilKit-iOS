import SwiftUI
import ZIMArchive

struct AskHistoryView: View {
    let library: InstalledLibrary
    let archives: [InstalledArchive]
    let onContinue: (AskHistoryThread) -> Void
    var onDelete: (UUID) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var threads: [AskHistoryThread]?
    @State private var loadError: String?
    @State private var deleteError: String?
    @State private var pendingDeletion: AskHistoryThread?

    var body: some View {
        NavigationStack {
            Group {
                if let threads {
                    if threads.isEmpty {
                        ContentUnavailableView("No saved conversations", systemImage: "clock")
                    } else {
                        List(threads) { thread in
                            NavigationLink {
                                AskHistoryThreadView(library: library, archives: archives, thread: thread) {
                                    onContinue(thread)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: thread.title).font(.headline).lineLimit(2)
                                    Text(thread.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("ask-history-thread-\(thread.id.uuidString)")
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    pendingDeletion = thread
                                }
                            }
                        }
                    }
                } else if let loadError {
                    ContentUnavailableView {
                        Label("Couldn’t open Ask history", systemImage: "exclamationmark.circle")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("Try again") { Task { await reload() } }
                    }
                } else {
                    ProgressView("Loading Ask history")
                }
            }
            .navigationTitle("Ask history")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task { await reload() }
            .confirmationDialog("Delete conversation?", isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ), titleVisibility: .visible, presenting: pendingDeletion) { thread in
                Button("Delete conversation", role: .destructive) {
                    Task { await delete(thread.id) }
                }
            } message: { thread in
                Text(verbatim: thread.title)
            }
            .alert("Couldn’t delete conversation", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deleteError ?? "")
            }
        }
    }

    private func reload() async {
        loadError = nil
        do {
            let saved = try await AskHistoryStore.shared.threads()
            if !Task.isCancelled { threads = saved }
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
        }
    }

    private func delete(_ id: UUID) async {
        do {
            try await AskHistoryStore.shared.delete(id)
            threads?.removeAll { $0.id == id }
            onDelete(id)
        } catch {
            deleteError = error.localizedDescription
        }
    }
}

private struct AskHistoryThreadView: View {
    let library: InstalledLibrary
    let archives: [InstalledArchive]
    let thread: AskHistoryThread
    let onContinue: () -> Void
    @State private var cited: SourceSelection?

    var body: some View {
        List {
            Section {
                Button("Continue conversation", systemImage: "arrowshape.turn.up.left", action: onContinue)
                    .accessibilityIdentifier("ask-history-continue")
            }
            ForEach(thread.turns) { turn in
                turnSection(turn)
            }
        }
        .navigationTitle("Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $cited) { selection in
            NavigationStack {
                sourceDestination(selection)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { cited = nil } }
                    }
            }
        }
    }

    private func turnSection(_ turn: AskHistoryTurn) -> some View {
        let quotes = turn.quoteIndices.filter(turn.sources.indices.contains)
        let quoteSet = Set(quotes)
        return Section {
            Text(verbatim: turn.question)
                .font(.headline)
                .textSelection(.enabled)
            NavigationLink {
                NearbyShareAskComposer(turn: turn)
            } label: {
                Label("Share this result nearby", systemImage: "dot.radiowaves.left.and.right")
            }
            .accessibilityIdentifier("nearby-share-ask")
            if let answer = turn.answer {
                if let modelTitle = turn.modelTitle {
                    Text(verbatim: modelTitle).font(.caption).foregroundStyle(.secondary)
                }
                Text(AnswerCitations.linkedText(answer, sourceCount: turn.sources.count))
                    .textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        guard let index = AnswerCitations.sourceIndex(from: url, sourceCount: turn.sources.count)
                        else { return .discarded }
                        cited = SourceSelection(question: turn.question, source: turn.sources[index])
                        return .handled
                    })
            }
            if !quotes.isEmpty {
                Text("Quotes from saved sources").font(.subheadline.weight(.semibold))
                ForEach(quotes, id: \.self) { index in
                    sourceRow(turn, index: index, isQuote: true)
                }
            }
            let remaining = turn.sources.indices.filter { !quoteSet.contains($0) }
            if !remaining.isEmpty {
                DisclosureGroup("Sources") {
                    ForEach(remaining, id: \.self) { index in
                        sourceRow(turn, index: index, isQuote: false)
                    }
                }
                .accessibilityIdentifier("ask-history-sources")
            }
        } header: {
            Text(turn.date.formatted(date: .abbreviated, time: .shortened))
        }
    }

    private func sourceRow(_ turn: AskHistoryTurn, index: Int, isQuote: Bool) -> some View {
        let source = turn.sources[index]
        return NavigationLink {
            sourceDestination(SourceSelection(question: turn.question, source: source))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "[\(index + 1)] \(source.title)").font(.headline)
                Text(verbatim: source.excerpt).font(.subheadline).lineLimit(isQuote ? nil : 3)
                Text(verbatim: source.origin).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("ask-history-source")
    }

    @ViewBuilder
    private func sourceDestination(_ selection: SourceSelection) -> some View {
        switch selection.source.location {
        case let .archive(id, path):
            if let archive = archives.first(where: { $0.id == id }) {
                ArchiveReaderView(library: library, archive: archive, articlePath: path)
            } else {
                AskHistorySourceView(source: selection.source, question: selection.question)
            }
        case .web:
            AskHistorySourceView(source: selection.source, question: selection.question)
        }
    }

    private struct SourceSelection: Identifiable {
        var id: UUID { source.id }
        let question: String
        let source: AskHistorySource
    }
}

private struct AskHistorySourceView: View {
    let source: AskHistorySource
    let question: String
    @State private var cachedText: String?
    @State private var editionCredit: NearbyPublicWebCredit?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: source.title).font(.headline)
                Text(verbatim: source.origin).font(.caption).foregroundStyle(.secondary)
                if let editionCredit { Text(verbatim: editionCredit.rights).font(.caption).foregroundStyle(.secondary) }
                Text(verbatim: source.excerpt)
                if let cachedText, cachedText != source.excerpt {
                    Divider()
                    Text("Saved page text").font(.subheadline.weight(.semibold))
                    Text(verbatim: cachedText)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Saved source")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadCachedPage() }
    }

    private func loadCachedPage() async {
        guard !Task.isCancelled, case let .web(url) = source.location else { return }
        if source.origin.contains(OnlineAskSavedSource.verifiedEditionMarker) {
            let edition = NearbyPublicWebCatalog.availableSources().first {
                $0.id == url && $0.verifiedReferenceOrigin == source.origin
            }
            cachedText = edition?.text
            editionCredit = edition?.publicWebCredit
            return
        }
        let cache = OnlineAskCache.shared
        let pages = (try? await cache.webSources()) ?? []
        if let text = Self.exactPageText(in: pages, url: url) {
            if !Task.isCancelled { cachedText = text }
            return
        }
        let answers = (try? await cache.search(question)) ?? []
        if !Task.isCancelled { cachedText = Self.exactPageText(in: answers.flatMap(\.sources), url: url) }
    }

    private static func exactPageText(in sources: [OnlineAskSavedSource], url: URL) -> String? {
        sources.first { source in
            (source.citation.url == url || source.resolvedURL == url) && source.text?.isEmpty == false
        }?.text
    }
}
