import Foundation

struct HouseholdFamilyEditForm: Sendable {
    let revision: UUID
    let notes: String?
    let pins: [HouseholdPlace]?
}

struct HouseholdFamilyEditRequest: Decodable, Sendable {
    static let maximumBodyBytes = 1_000_000

    enum Operation: String, Decodable, Sendable {
        case notes, addPin, updatePin, removePin
    }

    struct Pin: Decodable, Sendable {
        let name: String
        let note: String
        let latitude: Double
        let longitude: Double

        fileprivate var validated: HouseholdPlace? {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.unicodeScalars.count <= 200, note.unicodeScalars.count <= 5_000,
                  latitude.isFinite, longitude.isFinite,
                  Self.validText(name, multiline: false), Self.validText(note, multiline: true) else { return nil }
            let place = HouseholdPlace(name: name, note: note, latitude: latitude, longitude: longitude)
            return place.isValid ? place : nil
        }

        fileprivate static func validText(_ text: String, multiline: Bool) -> Bool {
            text.unicodeScalars.allSatisfy {
                switch $0.properties.generalCategory {
                case .control: multiline && "\r\n\t".unicodeScalars.contains($0)
                case .lineSeparator, .paragraphSeparator: multiline
                default: true
                }
            }
        }
    }

    let revision: UUID
    let operation: Operation
    let notes: String?
    let pinID: UUID?
    let pin: Pin?
}

enum HouseholdFamilyEditResult: Equatable, Sendable {
    case saved, conflict, denied, invalid, storage
}

@MainActor
final class HouseholdFamilyEditing {
    private let store: HouseholdStore
    private let includesNotes: Bool
    private let includesPins: Bool
    private var selectedPinIDs: Set<UUID>
    private var displayed: HouseholdSnapshot
    private var revision = UUID()

    var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            // Capture the live fields before freezing them, or refresh them when opting back in.
            refreshFromStore()
            revision = UUID()
        }
    }

    init(store: HouseholdStore, snapshot: HouseholdSnapshot, includesNotes: Bool, includesPins: Bool, enabled: Bool) {
        self.store = store
        self.includesNotes = includesNotes
        self.includesPins = includesPins
        self.enabled = enabled
        let pins = includesPins ? snapshot.pins.map(Self.visiblePin) : []
        selectedPinIDs = Set(pins.map(\.id))
        displayed = HouseholdSnapshot(notes: includesNotes ? snapshot.notes : "", home: snapshot.home, pins: pins)
    }

    func view() -> (snapshot: HouseholdSnapshot, form: HouseholdFamilyEditForm?) {
        guard enabled, includesNotes || includesPins else { return (displayed, nil) }
        refreshFromStore()
        let form = HouseholdFamilyEditForm(revision: revision, notes: includesNotes ? displayed.notes : nil,
                                           pins: includesPins ? displayed.pins : nil)
        return (displayed, form)
    }

    func apply(_ edit: HouseholdFamilyEditRequest) -> HouseholdFamilyEditResult {
        let includesField = edit.operation == .notes ? includesNotes : includesPins
        guard enabled, includesField else { return .denied }
        refreshFromStore()
        guard edit.revision == revision else { return .conflict }
        do {
            switch edit.operation {
            case .notes:
                guard let notes = edit.notes, edit.pinID == nil, edit.pin == nil,
                      notes.unicodeScalars.count <= 100_000,
                      HouseholdFamilyEditRequest.Pin.validText(notes, multiline: true) else { return .invalid }
                try store.saveNotes(notes)
            case .addPin:
                guard edit.notes == nil, edit.pinID == nil, let pin = edit.pin?.validated,
                      store.snapshot.pins.count < 1_000 else { return .invalid }
                try store.savePin(pin)
                selectedPinIDs.insert(pin.id)
            case .updatePin:
                guard edit.notes == nil, let id = edit.pinID, let input = edit.pin?.validated else { return .invalid }
                guard var pin = currentSelectedPin(id) else { return .denied }
                pin.name = input.name
                pin.note = input.note
                pin.latitude = input.latitude
                pin.longitude = input.longitude
                try store.savePin(pin)
            case .removePin:
                guard edit.notes == nil, edit.pin == nil, let id = edit.pinID else { return .invalid }
                guard currentSelectedPin(id) != nil else { return .denied }
                try store.removePin(id)
            }
        } catch {
            return .storage
        }
        refreshFromStore()
        return .saved
    }

    private func currentSelectedPin(_ id: UUID) -> HouseholdPlace? {
        guard selectedPinIDs.contains(id) else { return nil }
        return store.snapshot.pins.first { $0.id == id }
    }

    private func refreshFromStore() {
        let notes = includesNotes ? store.snapshot.notes : ""
        let pins = includesPins ? store.snapshot.pins.filter { selectedPinIDs.contains($0.id) }.map(Self.visiblePin) : []
        guard notes != displayed.notes || pins != displayed.pins else { return }
        displayed.notes = notes
        displayed.pins = pins
        revision = UUID()
    }

    private static func visiblePin(_ pin: HouseholdPlace) -> HouseholdPlace {
        var visible = pin
        visible.desktopPinID = nil
        visible.desktopHomeZoom = nil
        return visible
    }
}
