import SwiftUI

extension Notification.Name {
    static let nearbySharedTextChanged = Notification.Name("nearbySharedTextChanged")
}

struct NearbyReceivedTextList: View {
    @State private var query = ""
    @State private var items: [NearbySharedTextStore.Item]?
    @State private var message: String?
    @State private var pendingRemoval: NearbySharedTextStore.Item?

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(.secondary) }
            if let items {
                if items.isEmpty {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView("No received items", systemImage: "doc.on.doc")
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
                ForEach(items) { item in
                    NavigationLink { NearbyReceivedTextDetail(item: item) } label: {
                        NearbyReceivedTextRow(item: item)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash", role: .destructive) { pendingRemoval = item }
                    }
                }
            } else if message == nil {
                ProgressView("Loading received items")
            }
        }
        .navigationTitle("Received from nearby")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search received items")
        .task(id: query) { await reload(query) }
        .onReceive(NotificationCenter.default.publisher(for: .nearbySharedTextChanged)) { _ in
            Task { await reload(query) }
        }
        .confirmationDialog("Remove this received item?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { item in
            Button("Remove", role: .destructive) { Task { await remove(item) } }
        } message: { item in
            Text(verbatim: item.content.title)
        }
    }

    private func reload(_ requested: String) async {
        do {
            let store = NearbySharedTextStore.shared
            let result = if requested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try await store.items()
            } else {
                try await store.search(requested)
            }
            guard !Task.isCancelled, query == requested else { return }
            message = nil
            items = result
        } catch is CancellationError {
        } catch {
            message = error.localizedDescription
        }
    }

    private func remove(_ item: NearbySharedTextStore.Item) async {
        do {
            try await NearbySharedTextStore.shared.remove(item.id)
            NotificationCenter.default.post(name: .nearbySharedTextChanged, object: nil)
        } catch {
            message = error.localizedDescription
        }
    }
}

struct NearbyReceivedTextRow: View {
    let item: NearbySharedTextStore.Item

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: item.content.title).font(.headline)
            if let question = item.content.question ?? item.content.answer {
                Text(verbatim: question).lineLimit(2)
            }
            Text(item.content.receivedKindTitle)
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct NearbyReceivedTextDetail: View {
    let item: NearbySharedTextStore.Item
    @State private var selectedCitation: NearbySharedText.Citation?

    var body: some View {
        List {
            Section {
                LabeledContent("Received from", value: "Nearby phone")
                if let provider = item.content.provider {
                    LabeledContent("Generated with", value: provider.title)
                }
                LabeledContent("Received on", value: item.receivedAt.formatted(date: .abbreviated, time: .shortened))
            }
            NearbySharedTextPreview(text: item.content, onCitation: { selectedCitation = $0 })
        }
        .navigationTitle(item.content.receivedKindTitle)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedCitation) { citation in
            NavigationStack {
                List {
                    Section {
                        Text(verbatim: "[\(citation.number)] \(citation.title)").font(.headline)
                        Text(verbatim: citation.origin).foregroundStyle(.secondary)
                        if let url = citation.url {
                            if item.content.kind == .onlineAnswer {
                                Link("Open publisher online", destination: url)
                            } else {
                                Text(verbatim: url.absoluteString)
                            }
                        }
                        if let excerpt = citation.excerpt { Text(verbatim: excerpt) }
                    }
                    .textSelection(.enabled)
                }
                .navigationTitle("Shared citation")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { selectedCitation = nil }
                    }
                }
            }
        }
    }
}


private extension NearbySharedText {
    var receivedKindTitle: String {
        switch kind {
        case .ask: "Shared Ask result"
        case .web: "Shared web source"
        case .onlineAnswer: "Shared online answer"
        }
    }
}
