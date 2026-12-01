import SwiftUI

struct NearbyShareAskComposer: View {
    let turn: AskHistoryTurn
    @State private var question: String
    @State private var answer: String
    @State private var includesQuestion = false
    @State private var includesAnswer = false
    @State private var includedCitations: Set<Int> = []
    @State private var includedExcerpts: Set<Int> = []
    @State private var drafts: [Int: String] = [:]
    @State private var preview: NearbySharedText?
    @State private var showingPreview = false
    @State private var error: String?
    @FocusState private var focusedField: String?

    init(turn: AskHistoryTurn) {
        self.turn = turn
        _question = State(initialValue: turn.question)
        _answer = State(initialValue: turn.answer ?? "")
    }

    var body: some View {
        Form {
            Section("Ask text") {
                Toggle("Include question", isOn: $includesQuestion)
                    .accessibilityIdentifier("nearby-share-include-question")
                if includesQuestion {
                    NearbyShareTextField(label: "Question", identifier: "nearby-share-question-text",
                                         text: $question, focus: $focusedField)
                }
                if turn.includedHouseholdNotes == true {
                    if turn.answer != nil {
                        Text("This answer used household notes and can’t be included.")
                            .foregroundStyle(.secondary)
                    }
                } else if turn.answer != nil {
                    Toggle("Include answer", isOn: $includesAnswer)
                        .accessibilityIdentifier("nearby-share-include-answer")
                    if includesAnswer {
                        NearbyShareTextField(label: "Answer", identifier: "nearby-share-answer-text",
                                             text: $answer, focus: $focusedField)
                    }
                }
            }
            if !turn.sources.isEmpty {
                Section {
                    ForEach(turn.sources.indices, id: \.self) { index in
                        citationRow(index)
                    }
                } header: {
                    Text("Citations")
                } footer: {
                    Text("Select citations and excerpts separately. Citation numbers match the original answer.")
                }
            }
        }
        .navigationTitle("Choose what to share")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Preview share", action: preparePreview)
                    .accessibilityIdentifier("nearby-share-preview")
                    .disabled(!includesQuestion && !includesAnswer && includedCitations.isEmpty)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .navigationDestination(isPresented: $showingPreview) {
            if let preview { NearbyShareTextReview(text: preview) }
        }
        .nearbyPreviewError($error)
    }

    @ViewBuilder
    private func citationRow(_ index: Int) -> some View {
        let source = turn.sources[index]
        Toggle(isOn: citationSelection(index)) {
            Text(verbatim: "[\(index + 1)] \(source.title)")
        }
        .accessibilityIdentifier("nearby-share-include-citation-\(index + 1)")
        if includedCitations.contains(index) {
            Text(verbatim: source.origin).font(.caption).foregroundStyle(.secondary)
            if !source.excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Toggle("Include excerpt for [\(index + 1)]", isOn: excerptSelection(index))
                    .accessibilityIdentifier("nearby-share-include-excerpt-\(index + 1)")
                if includedExcerpts.contains(index) {
                    NearbyShareTextField(label: "Excerpt", identifier: "nearby-share-excerpt-text-\(index + 1)", text: Binding(
                        get: { drafts[index] ?? source.excerpt },
                        set: { drafts[index] = $0 }
                    ), focus: $focusedField)
                }
            }
        }
    }

    private func citationSelection(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { includedCitations.contains(index) },
            set: { selected in
                if selected {
                    includedCitations.insert(index)
                } else {
                    includedCitations.remove(index)
                    includedExcerpts.remove(index)
                }
            }
        )
    }

    private func excerptSelection(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { includedExcerpts.contains(index) },
            set: { selected in
                if selected { includedExcerpts.insert(index) }
                else { includedExcerpts.remove(index) }
            }
        )
    }

    private func preparePreview() {
        let citations = includedCitations.sorted().map { index in
            let source = turn.sources[index]
            let url: URL?
            if case let .web(address) = source.location {
                url = NearbySharedText.safePublisherURL(address)
            } else {
                url = nil
            }
            return NearbySharedText.Citation(
                number: index + 1, title: source.title, origin: source.origin,
                excerpt: includedExcerpts.contains(index) ? (drafts[index] ?? source.excerpt) : nil, url: url
            )
        }
        let payload = NearbySharedText(
            kind: .ask, title: "Shared Ask result", date: turn.date,
            question: includesQuestion ? question : nil,
            answer: includesAnswer && turn.includedHouseholdNotes != true ? answer : nil, citations: citations
        )
        guard let payload, (try? payload.encoded()) != nil else {
            error = "Check that the selected fields contain text. You can shorten them or share fewer citations."
            return
        }
        error = nil
        preview = payload
        focusedField = nil
        showingPreview = true
    }
}

struct NearbyShareOnlineAnswerComposer: View {
    let draft: NearbyOnlineAnswerDraft
    @State private var question: String
    @State private var answer: String
    @State private var includesQuestion = false
    @State private var includedPublisherText: Set<Int> = []
    @State private var editedPublisherText: [Int: String] = [:]
    @State private var preview: NearbySharedText?
    @State private var showingPreview = false
    @State private var error: String?
    @FocusState private var focusedField: String?

    init(draft: NearbyOnlineAnswerDraft) {
        self.draft = draft
        _question = State(initialValue: draft.question)
        _answer = State(initialValue: draft.answer)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Include question", isOn: $includesQuestion)
                    .accessibilityIdentifier("nearby-share-include-question")
                if includesQuestion {
                    NearbyShareTextField(label: "Question", identifier: "nearby-share-question-text",
                                         text: $question, focus: $focusedField)
                }
                NearbyShareTextField(label: "Answer", identifier: "nearby-share-answer-text",
                                     text: $answer, focus: $focusedField)
            } header: {
                Text("\(draft.provider.title) answer")
            } footer: {
                Text("The answer and its source links are shared together. Keep the citation numbers when editing.")
            }
            Section {
                ForEach(draft.citations, id: \.citation.number) { source in
                    citationRow(source)
                }
            } header: {
                Text("Sources")
            } footer: {
                Text("You can also include text saved directly from each publisher.")
            }
        }
        .navigationTitle("Review online answer")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Preview share", action: preparePreview)
                    .accessibilityIdentifier("nearby-share-preview")
                    .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .navigationDestination(isPresented: $showingPreview) {
            if let preview { NearbyShareTextReview(text: preview) }
        }
        .nearbyPreviewError($error)
    }

    @ViewBuilder
    private func citationRow(_ source: NearbyOnlineAnswerDraft.Source) -> some View {
        let citation = source.citation
        let number = citation.number
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "[\(number)] \(citation.title)").font(.headline)
            if let url = citation.url {
                Text(verbatim: url.absoluteString).font(.caption).foregroundStyle(.secondary)
            }
        }
        if let publisherText = source.publisherText {
            Toggle("Include publisher text for [\(number)]", isOn: Binding(
                get: { includedPublisherText.contains(number) },
                set: { selected in
                    if selected { includedPublisherText.insert(number) }
                    else { includedPublisherText.remove(number) }
                }
            ))
            .accessibilityIdentifier("nearby-share-include-publisher-text-\(number)")
            if includedPublisherText.contains(number) {
                NearbyShareTextField(label: "Publisher text", identifier: "nearby-share-publisher-text-\(number)", text: Binding(
                    get: { editedPublisherText[number] ?? publisherText },
                    set: { editedPublisherText[number] = $0 }
                ), focus: $focusedField)
            }
        }
    }

    private func preparePreview() {
        let excerpts = draft.citations.reduce(into: [Int: String]()) { selection, source in
            let number = source.citation.number
            if includedPublisherText.contains(number) {
                selection[number] = editedPublisherText[number] ?? source.publisherText
            }
        }
        do {
            let payload = try draft.payload(question: includesQuestion ? question : nil, answer: answer, excerpts: excerpts)
            error = nil
            preview = payload
            focusedField = nil
            showingPreview = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct NearbyShareWebComposer: View {
    @State private var title: String
    @State private var text: String
    @State private var address: String
    @State private var preview: NearbySharedText?
    @State private var showingPreview = false
    @State private var error: String?
    @FocusState private var focusedField: String?

    init(title: String, text: String, url: URL) {
        _title = State(initialValue: NearbyPrivateLibrary.displayTitle(title))
        _text = State(initialValue: text)
        _address = State(initialValue: url.absoluteString)
    }

    var body: some View {
        Form {
            Section("Publisher source") {
                TextField("Title", text: $title)
                    .focused($focusedField, equals: "nearby-share-web-title")
                    .accessibilityIdentifier("nearby-share-web-title")
                TextField("Publisher URL", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: "nearby-share-web-url")
                    .accessibilityIdentifier("nearby-share-web-url")
                NearbyShareTextField(label: "Page text", identifier: "nearby-share-web-text",
                                     text: $text, focus: $focusedField)
            }
        }
        .navigationTitle("Review publisher source")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Preview share", action: preparePreview)
                    .accessibilityIdentifier("nearby-share-preview")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .navigationDestination(isPresented: $showingPreview) {
            if let preview { NearbyShareTextReview(text: preview) }
        }
        .nearbyPreviewError($error)
    }

    private func preparePreview() {
        guard let url = NearbySharedText.safePublisherURL(URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines))) else {
            error = "Enter a public publisher URL beginning with https:// or http://."
            return
        }
        guard let payload = NearbySharedText(kind: .web, title: title, webText: text, webURL: url),
              (try? payload.encoded()) != nil else {
            error = "Enter a short title and page text. Shorten the text if it exceeds the sharing limit."
            return
        }
        error = nil
        preview = payload
        focusedField = nil
        showingPreview = true
    }
}

private extension View {
    func nearbyPreviewError(_ error: Binding<String?>) -> some View {
        alert("Couldn’t preview share", isPresented: Binding(
            get: { error.wrappedValue != nil },
            set: { if !$0 { error.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}

private struct NearbyShareTextField: View {
    let label: String
    let identifier: String
    @Binding var text: String
    let focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.semibold))
            TextEditor(text: $text)
                .frame(minHeight: 100, maxHeight: 220)
                .focused(focus, equals: identifier)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
        }
    }
}

private struct NearbyShareTextReview: View {
    let text: NearbySharedText

    var body: some View {
        List {
            NearbySharedTextPreview(text: text)
            NavigationLink {
                NearbyPrivateSendView(text: text)
            } label: {
                Label("Pair with recipient", systemImage: "qrcode")
            }
            .accessibilityIdentifier("nearby-share-pair")
        }
        .navigationTitle("Share preview")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NearbySharedTextPreview: View {
    let text: NearbySharedText
    var onCitation: ((NearbySharedText.Citation) -> Void)? = nil

    var body: some View {
        Section {
            Text(verbatim: text.title).font(.headline)
            Text(text.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
        if let question = text.question {
            Section("Question") { Text(verbatim: question).textSelection(.enabled) }
        }
        if let answer = text.answer {
            Section("Answer") {
                if onCitation != nil || text.kind == .onlineAnswer {
                    Text(AnswerCitations.linkedText(answer, sourceCount: 64,
                                                   availableIndices: Set(text.citations.map { $0.number - 1 })))
                        .textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in
                            guard let index = AnswerCitations.sourceIndex(from: url, sourceCount: 64),
                                  let citation = text.citations.first(where: { $0.number == index + 1 }) else {
                                return .discarded
                            }
                            if text.kind == .onlineAnswer, let publisher = citation.url {
                                return .systemAction(publisher)
                            }
                            guard let onCitation else { return .discarded }
                            onCitation(citation)
                            return .handled
                        })
                } else {
                    Text(verbatim: answer).textSelection(.enabled)
                }
            }
        }
        if !text.citations.isEmpty {
            Section("Citations") {
                ForEach(text.citations) { citation in
                    if text.kind == .onlineAnswer, let url = citation.url {
                        publisherCitation(citation, url: url)
                    } else if let onCitation {
                        Button { onCitation(citation) } label: { citationText(citation) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("nearby-shared-citation-\(citation.number)")
                    } else {
                        citationText(citation).textSelection(.enabled)
                    }
                }
            }
        }
        if let url = text.webURL {
            Section("Publisher URL") { Text(verbatim: url.absoluteString).textSelection(.enabled) }
        }
        if let body = text.webText {
            Section("Page text") { Text(verbatim: body).textSelection(.enabled) }
        }
    }

    private func citationText(_ citation: NearbySharedText.Citation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "[\(citation.number)] \(citation.title)").font(.headline)
            Text(verbatim: citation.origin).font(.caption).foregroundStyle(.secondary)
            if let url = citation.url { Text(verbatim: url.absoluteString).font(.caption) }
            if let excerpt = citation.excerpt { Text(verbatim: excerpt) }
        }
    }

    private func publisherCitation(_ citation: NearbySharedText.Citation, url: URL) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: "[\(citation.number)] \(citation.title)").font(.headline)
            Text(verbatim: citation.origin).font(.caption).foregroundStyle(.secondary)
            Link(destination: url) {
                Label("Open original source", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("nearby-shared-original-\(citation.number)")
            Text(verbatim: url.absoluteString).font(.caption).textSelection(.enabled)
            if let excerpt = citation.excerpt {
                if let onCitation {
                    Button("Read saved excerpt", systemImage: "doc.text") { onCitation(citation) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("nearby-shared-excerpt-\(citation.number)")
                } else {
                    Text("Saved publisher text").font(.subheadline.weight(.semibold))
                    Text(verbatim: excerpt).textSelection(.enabled)
                }
            }
        }
    }
}
