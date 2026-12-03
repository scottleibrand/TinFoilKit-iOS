import SwiftUI

struct DesktopPlacesEditor: View {
    let kit: DesktopKitConnection
    let kitName: String
    let phoneHome: HouseholdPlace?
    let store: DesktopPlaceDraftStore

    @Environment(\.dismiss) private var dismiss
    @State private var current: HouseholdSnapshot?
    @State private var draft: DesktopPlaceDraftStore.Draft?
    @State private var stored = false
    @State private var loadError: String?
    @State private var draftIssue: String?

    var body: some View {
        NavigationStack {
            Form {
                if let current {
                    Section("Home") {
                        if let home = current.home { placeRow(home) }
                        Button(current.home == nil ? "Set desktop Home" : "Edit desktop Home") {
                            open(.home, previous: current.home)
                        }
                    }
                    Section("Pins") {
                        Button("Add desktop pin", systemImage: "plus") {
                            open(.pin, previous: nil)
                        }
                        ForEach(current.pins) { pin in
                            Button {
                                open(.pin, previous: pin)
                            } label: { placeRow(pin) }
                                .accessibilityIdentifier("desktop-saved-pin-\(pin.id.uuidString)")
                        }
                    }
                } else if let loadError {
                    Text(loadError)
                    Button("Try again") { Task { await load() } }
                } else {
                    ProgressView("Reading desktop places")
                }
                if let draftIssue { Text(draftIssue).foregroundStyle(.secondary) }
            }
            .navigationTitle("Desktop places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $draft) { draft in
                DesktopPlaceEditForm(kit: kit, edit: draft, phoneHome: phoneHome, store: store, stored: stored) {
                    current = $0
                }
            }
            .task { await load() }
        }
    }

    private func open(_ kind: DesktopPlaceDraftStore.Draft.Kind, previous: HouseholdPlace?) {
        let place = previous ?? HouseholdPlace(name: kind == .home ? "Home" : "", latitude: 0, longitude: 0)
        let edit = DesktopPlaceDraftStore.Draft(kitID: kit.draftIdentity, kitName: kitName, kind: kind,
                                               previous: previous, place: place,
                                               coordinates: previous?.coordinateText ?? "")
        do {
            let existing = try store.load(id: edit.id)
            stored = existing != nil
            draft = existing ?? edit
            draftIssue = nil
        } catch {
            draftIssue = error.localizedDescription
        }
    }

    private func load() async {
        loadError = nil
        do { current = try await kit.sharedPlaces() }
        catch where Task.isCancelled {}
        catch { loadError = error.localizedDescription }
    }
}

extension DesktopPlaceDraftStore.Draft {
    var displayName: String {
        if kind == .home { return "Desktop Home" }
        let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Desktop pin" : name
    }
}

struct DesktopPlaceEditForm: View {
    let kit: DesktopKitConnection?
    let edit: DesktopPlaceDraftStore.Draft
    let phoneHome: HouseholdPlace?
    let store: DesktopPlaceDraftStore
    let onChange: (HouseholdSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var previous: HouseholdPlace?
    @State private var draft: HouseholdPlace
    @State private var coordinates: String
    @State private var latest: HouseholdSnapshot?
    @State private var saving = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var error: String?
    @State private var storageIssue: String?
    @State private var storedDraft: Bool
    @State private var writeTask: Task<Void, Never>?
    @State private var sent = false
    @State private var finished = false

    init(kit: DesktopKitConnection?, edit: DesktopPlaceDraftStore.Draft, phoneHome: HouseholdPlace?,
         store: DesktopPlaceDraftStore, stored: Bool,
         onChange: @escaping (HouseholdSnapshot) -> Void) {
        self.kit = kit
        self.edit = edit
        self.phoneHome = phoneHome
        self.store = store
        self.onChange = onChange
        _previous = State(initialValue: edit.previous)
        _draft = State(initialValue: edit.place)
        _coordinates = State(initialValue: edit.coordinates)
        _storedDraft = State(initialValue: stored)
    }

    private var candidate: HouseholdPlace? {
        var place = draft
        place.name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.name.isEmpty, place.name.unicodeScalars.count <= 200,
              place.note.unicodeScalars.count <= 5_000 else { return nil }
        if coordinates != draft.coordinateText {
            guard let point = MapCoordinateText.parse(coordinates) else { return nil }
            place.latitude = point.latitude
            place.longitude = point.longitude
        }
        return place
    }

    private var hasDraft: Bool {
        if let previous {
            let samePlace = edit.kind == .home
                ? DesktopHouseholdFiles.representsSameHome(draft, previous)
                : DesktopHouseholdFiles.representsSamePin(draft, previous)
            return !samePlace || coordinates != previous.coordinateText
        }
        return !coordinates.isEmpty || !draft.note.isEmpty || draft.name != (edit.kind == .home ? "Home" : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let latest {
                    Section("Place changed on the desktop") {
                        if let place = changedPlace(in: latest) { placeRow(place) }
                        else { Text("This place was removed on the desktop.") }
                        Button("Use desktop version") { resolve(latest, keepDraft: false) }
                        Button("Keep my draft") { resolve(latest, keepDraft: true) }
                    }
                }
                Section {
                    TextField("Name", text: tracked($draft.name))
                    TextField("Latitude and longitude", text: tracked($coordinates))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if edit.kind == .pin {
                        TextField("Note", text: tracked($draft.note), axis: .vertical)
                            .accessibilityIdentifier("desktop-place-note")
                    } else if let phoneHome {
                        Button("Use iPhone Home") {
                            draft.name = phoneHome.name
                            draft.latitude = phoneHome.latitude
                            draft.longitude = phoneHome.longitude
                            draft.desktopHomeZoom = phoneHome.desktopHomeZoom
                            coordinates = draft.coordinateText
                            scheduleWrite()
                        }
                    }
                } footer: {
                    Text(kit == nil
                         ? "Pair with this desktop kit again to send your draft."
                         : "Use decimal or degrees, minutes, and seconds coordinates. Save updates the paired kit when family editing is enabled.")
                }
                .privacySensitive()
                .disabled(saving || sent)
                if kit != nil, edit.kind == .pin, previous != nil, !sent {
                    Button("Delete desktop pin", role: .destructive) { confirmingDelete = true }
                        .disabled(latest != nil || saving)
                }
                if saving { ProgressView("Updating desktop kit") }
                if let error { Text(error).foregroundStyle(.secondary) }
                if let storageIssue { Text(storageIssue).foregroundStyle(.secondary) }
                if hasDraft && !sent {
                    if storedDraft && writeTask == nil && storageIssue == nil {
                        Label("Draft saved on this phone", systemImage: "checkmark.circle")
                    }
                    Button("Discard draft", role: .destructive) { confirmingDiscard = true }.disabled(saving)
                } else if sent {
                    Label("Saved to desktop kit", systemImage: "checkmark.circle")
                }
            }
            .navigationTitle(edit.kind == .home ? "Desktop Home" : "Desktop pin")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        if flushDraft() {
                            finished = true
                            dismiss()
                        }
                    }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let candidate { Task { await save(candidate) } }
                    }
                    .disabled(kit == nil || candidate == nil || !hasDraft || latest != nil || saving || sent)
                }
            }
            .confirmationDialog("Delete this pin from the desktop kit?", isPresented: $confirmingDelete,
                                titleVisibility: .visible, presenting: previous) { pin in
                if let kit {
                    Button("Delete from desktop kit", role: .destructive) {
                        Task { await update { try await kit.removeSharedPin(pin) } }
                    }
                }
            } message: { pin in
                Text(pin.name)
            }
            .alert("Discard your draft?", isPresented: $confirmingDiscard) {
                Button("Discard draft", role: .destructive) {
                    if cancelWriteAndRemove() {
                        finished = true
                        dismiss()
                    }
                }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(saving || hasDraft)
        .onChange(of: scenePhase) {
            if scenePhase != .active && !finished { _ = flushDraft() }
        }
        .onDisappear {
            if !finished { _ = flushDraft() }
        }
    }

    private func save(_ candidate: HouseholdPlace) async {
        guard let kit, kit.draftIdentity == edit.kitID, !saving, latest == nil, flushDraft() else { return }
        await update {
            switch edit.kind {
            case .home: try await kit.saveSharedHome(candidate, replacing: previous)
            case .pin: try await kit.saveSharedPin(candidate, replacing: previous)
            }
        }
    }

    private func update(_ operation: () async throws -> DesktopKitConnection.PlacesEditResult) async {
        guard !saving, latest == nil else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            switch try await operation() {
            case .saved(let places):
                onChange(places)
                sent = true
                if cancelWriteAndRemove() {
                    finished = true
                    dismiss()
                }
            case .changed(let places):
                onChange(places)
                latest = places
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func changedPlace(in places: HouseholdSnapshot) -> HouseholdPlace? {
        switch edit.kind {
        case .home: places.home
        case .pin: places.pins.first { $0.id == draft.id }
        }
    }

    private func resolve(_ places: HouseholdSnapshot, keepDraft: Bool) {
        let current = changedPlace(in: places)
        if !keepDraft && !cancelWriteAndRemove() { return }
        previous = current
        latest = nil
        if !keepDraft {
            guard let current else {
                finished = true
                dismiss()
                return
            }
            draft = current
            coordinates = current.coordinateText
        } else {
            _ = flushDraft()
        }
    }

    private func tracked(_ value: Binding<String>) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { text in
            guard !saving && !sent else { return }
            value.wrappedValue = text
            scheduleWrite()
        })
    }

    private func scheduleWrite() {
        writeTask?.cancel()
        writeTask = Task {
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            writeTask = nil
            _ = persistDraft()
        }
    }

    private func flushDraft() -> Bool {
        writeTask?.cancel()
        writeTask = nil
        return persistDraft()
    }

    private func persistDraft() -> Bool {
        guard hasDraft && !sent else { return storedDraft ? cancelWriteAndRemove() : true }
        do {
            try store.save(.init(kitID: edit.kitID, kitName: edit.kitName, kind: edit.kind,
                                 previous: previous, place: draft, coordinates: coordinates))
            storedDraft = true
            storageIssue = nil
            return true
        } catch {
            storageIssue = error.localizedDescription
            return false
        }
    }

    private func cancelWriteAndRemove() -> Bool {
        writeTask?.cancel()
        writeTask = nil
        do {
            try store.remove(id: edit.id)
            storedDraft = false
            storageIssue = nil
            return true
        } catch {
            storageIssue = error.localizedDescription
            return false
        }
    }
}

private func placeRow(_ place: HouseholdPlace) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(place.name)
        Text(place.coordinateText).foregroundStyle(.secondary)
        if !place.note.isEmpty { Text(place.note).foregroundStyle(.secondary) }
    }
    .privacySensitive()
}
