import SwiftUI

struct DesktopNotesEditor: View {
    let kit: DesktopKitConnection?
    let kitName: String
    let draftID: String
    let store: DesktopNotesDraftStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var editing: Bool
    @State private var base: DesktopKitConnection.SharedNotes?
    @State private var conflict: DesktopKitConnection.SharedNotes?
    @State private var draft = ""
    @State private var loading = true
    @State private var saving = false
    @State private var issue: String?
    @State private var storageIssue: String?
    @State private var saved = false
    @State private var storedDraft = false
    @State private var writeTask: Task<Void, Never>?
    @State private var confirmingDiscard = false

    private var hasDraft: Bool { base.map { !$0.matches(draft) } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if base != nil {
                    if let conflict {
                        Section("Notes changed on the desktop") {
                            Text(conflict.text.isEmpty ? "The desktop notes are now empty." : conflict.text)
                                .textSelection(.enabled)
                                .privacySensitive()
                            Button("Use desktop notes") { resolve(conflict, keepDraft: false) }
                            Button("Keep my draft") { resolve(conflict, keepDraft: true) }
                        }
                    }
                    Section {
                        TextEditor(text: Binding(get: { draft }, set: edit))
                            .frame(minHeight: 150)
                            .focused($editing)
                            .accessibilityLabel("Desktop notes")
                            .privacySensitive()
                            .disabled(saving)
                    } footer: {
                        Text(kit == nil
                             ? "Pair with this desktop kit again to send your draft."
                             : "Save updates the paired desktop kit when its host allows family editing.")
                    }
                }
                if loading { ProgressView("Reading desktop notes") }
                if saving { ProgressView("Saving desktop notes") }
                if let issue {
                    Text(issue).foregroundStyle(.secondary)
                    if kit != nil && !loading && !saving && base == nil {
                        Button("Try again") { Task { await load() } }
                    }
                }
                if let storageIssue { Text(storageIssue).foregroundStyle(.secondary) }
                if hasDraft {
                    if storedDraft && writeTask == nil && storageIssue == nil {
                        Label("Draft saved on this phone", systemImage: "checkmark.circle")
                    }
                    Button("Discard draft", role: .destructive) { confirmingDiscard = true }.disabled(saving)
                } else if saved {
                    Label("Saved to desktop kit", systemImage: "checkmark.circle")
                }
            }
            .navigationTitle("Desktop notes")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        if flushDraft() { dismiss() }
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(kit == nil || !hasDraft || conflict != nil || loading || saving)
                }
            }
            .confirmationDialog("Discard your desktop notes draft?", isPresented: $confirmingDiscard,
                                titleVisibility: .visible) {
                Button("Discard draft", role: .destructive) {
                    writeTask?.cancel()
                    writeTask = nil
                    guard removeDraft() else { return }
                    if let base { draft = base.text }
                    dismiss()
                }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(saving || hasDraft)
        .task { await load() }
        .onChange(of: scenePhase) {
            if scenePhase != .active { _ = flushDraft() }
        }
        .onDisappear { _ = flushDraft() }
    }

    private func edit(_ text: String) {
        draft = text
        saved = false
        writeTask?.cancel()
        writeTask = Task {
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            writeTask = nil
            _ = persistDraft()
        }
    }

    private func load() async {
        loading = true
        issue = nil
        defer { loading = false }
        if base == nil {
            do {
                if let cached = try store.load(id: draftID) {
                    base = cached.base
                    draft = cached.text
                    storedDraft = true
                }
            } catch {
                storageIssue = error.localizedDescription
            }
        }
        guard let kit else {
            if base == nil && storageIssue == nil { issue = "This draft is no longer saved on this phone." }
            return
        }
        do {
            let notes = try await kit.sharedNotes()
            try Task.checkCancellation()
            if !hasDraft || notes.matches(draft) {
                base = notes
                draft = notes.text
                _ = flushDraft()
            } else if base?.version != notes.version {
                conflict = notes
            }
        } catch where Task.isCancelled {
        } catch {
            issue = error.localizedDescription
        }
    }

    private func save() async {
        guard let kit, kit.draftIdentity == draftID, let base, hasDraft, conflict == nil,
              !loading, !saving, flushDraft() else { return }
        editing = false
        issue = nil
        saved = false
        saving = true
        defer { saving = false }
        do {
            switch try await kit.saveSharedNotes(draft, basedOn: base) {
            case .saved(let notes):
                self.base = notes
                draft = notes.text
                saved = true
                _ = removeDraft()
            case .conflict(let notes):
                conflict = notes
            }
        } catch {
            issue = error.localizedDescription
        }
    }

    private func resolve(_ notes: DesktopKitConnection.SharedNotes, keepDraft: Bool) {
        if !keepDraft {
            guard removeDraft() else { return }
            draft = notes.text
        }
        base = notes
        conflict = nil
        _ = flushDraft()
    }

    private func flushDraft() -> Bool {
        writeTask?.cancel()
        writeTask = nil
        return persistDraft()
    }

    private func persistDraft() -> Bool {
        guard let base else { return true }
        guard hasDraft else { return storedDraft ? removeDraft() : true }
        do {
            try store.save(.init(id: draftID, kitName: kitName, base: base, text: draft))
            storedDraft = true
            storageIssue = nil
            return true
        } catch {
            storageIssue = error.localizedDescription
            return false
        }
    }

    private func removeDraft() -> Bool {
        do {
            try store.remove(id: draftID)
            storedDraft = false
            storageIssue = nil
            return true
        } catch {
            storageIssue = error.localizedDescription
            return false
        }
    }
}
