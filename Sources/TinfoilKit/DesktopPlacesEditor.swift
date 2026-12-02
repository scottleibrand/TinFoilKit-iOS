import SwiftUI

struct DesktopPlacesEditor: View {
    let kit: DesktopKitConnection
    let phoneHome: HouseholdPlace?

    @Environment(\.dismiss) private var dismiss
    @State private var current: HouseholdSnapshot?
    @State private var draft: DesktopPlaceDraft?
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            Form {
                if let current {
                    Section("Home") {
                        if let home = current.home { placeRow(home) }
                        Button(current.home == nil ? "Set desktop Home" : "Edit desktop Home") {
                            draft = DesktopPlaceDraft(kind: .home, previous: current.home)
                        }
                    }
                    Section("Pins") {
                        Button("Add desktop pin", systemImage: "plus") {
                            draft = DesktopPlaceDraft(kind: .pin, previous: nil)
                        }
                        ForEach(current.pins) { pin in
                            Button {
                                draft = DesktopPlaceDraft(kind: .pin, previous: pin)
                            } label: { placeRow(pin) }
                        }
                    }
                } else if let loadError {
                    Text(loadError)
                    Button("Try again") { Task { await load() } }
                } else {
                    ProgressView("Reading desktop places")
                }
            }
            .navigationTitle("Desktop places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $draft) { draft in
                DesktopPlaceEditForm(kit: kit, edit: draft, phoneHome: phoneHome) { current = $0 }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loadError = nil
        do { current = try await kit.sharedPlaces() }
        catch where Task.isCancelled {}
        catch { loadError = error.localizedDescription }
    }
}

private struct DesktopPlaceDraft: Identifiable {
    enum Kind { case home, pin }

    let id = UUID()
    let kind: Kind
    let previous: HouseholdPlace?

    var seed: HouseholdPlace {
        previous ?? HouseholdPlace(name: kind == .home ? "Home" : "", latitude: 0, longitude: 0)
    }
}

private struct DesktopPlaceEditForm: View {
    let kit: DesktopKitConnection
    let edit: DesktopPlaceDraft
    let phoneHome: HouseholdPlace?
    let onChange: (HouseholdSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var previous: HouseholdPlace?
    @State private var draft: HouseholdPlace
    @State private var coordinates: String
    @State private var latest: HouseholdSnapshot?
    @State private var saving = false
    @State private var confirmingDelete = false
    @State private var confirmingDiscard = false
    @State private var error: String?

    init(kit: DesktopKitConnection, edit: DesktopPlaceDraft, phoneHome: HouseholdPlace?,
         onChange: @escaping (HouseholdSnapshot) -> Void) {
        self.kit = kit
        self.edit = edit
        self.phoneHome = phoneHome
        self.onChange = onChange
        _previous = State(initialValue: edit.previous)
        _draft = State(initialValue: edit.seed)
        _coordinates = State(initialValue: edit.previous?.coordinateText ?? "")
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
                    TextField("Name", text: $draft.name)
                    TextField("Latitude and longitude", text: $coordinates)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if edit.kind == .pin {
                        TextField("Note", text: $draft.note, axis: .vertical)
                    } else if let phoneHome {
                        Button("Use iPhone Home") {
                            draft.name = phoneHome.name
                            draft.latitude = phoneHome.latitude
                            draft.longitude = phoneHome.longitude
                            draft.desktopHomeZoom = phoneHome.desktopHomeZoom
                            coordinates = draft.coordinateText
                        }
                    }
                } footer: {
                    Text("Use decimal or degrees, minutes, and seconds coordinates. Saving updates the paired desktop kit when its host allows family editing.")
                }
                .privacySensitive()
                .disabled(saving)
                if edit.kind == .pin, previous != nil {
                    Button("Delete desktop pin", role: .destructive) { confirmingDelete = true }
                        .disabled(latest != nil || saving)
                }
                if saving { ProgressView("Updating desktop kit") }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .navigationTitle(edit.kind == .home ? "Desktop Home" : "Desktop pin")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasDraft { confirmingDiscard = true }
                        else { dismiss() }
                    }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let candidate { Task { await save(candidate) } }
                    }
                    .disabled(candidate == nil || !hasDraft || latest != nil || saving)
                }
            }
            .confirmationDialog("Delete this pin from the desktop kit?", isPresented: $confirmingDelete,
                                titleVisibility: .visible, presenting: previous) { pin in
                Button("Delete from desktop kit", role: .destructive) {
                    Task { await update { try await kit.removeSharedPin(pin) } }
                }
            } message: { pin in
                Text(pin.name)
            }
            .alert("Discard your draft?", isPresented: $confirmingDiscard) {
                Button("Discard draft", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(saving || hasDraft)
    }

    private func save(_ candidate: HouseholdPlace) async {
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
                dismiss()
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
        previous = current
        latest = nil
        if !keepDraft {
            guard let current else { dismiss(); return }
            draft = current
            coordinates = current.coordinateText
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
