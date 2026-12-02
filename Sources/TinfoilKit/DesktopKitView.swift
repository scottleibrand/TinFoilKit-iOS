import SafariServices
import SwiftUI
import VisionKit
import ZIMArchive

struct DesktopKitView: View {
    let library: InstalledLibrary
    @ObservedObject var household: HouseholdStore
    let onImport: () async -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @AppStorage("lastOfflineMapPosition") private var lastMapPosition = ""
    @StateObject private var discovery = DesktopKitDiscovery()
    @State private var findingKits = false
    @State private var selectedKit: DesktopKitDiscovery.Kit?
    @State private var kit: DesktopKitConnection?
    @State private var catalog: DesktopKitConnection.Catalog?
    @State private var operation: Task<Void, Never>?
    @State private var progress: Double?
    @State private var message: String?
    @State private var showingScanner = false
    @State private var address = ""
    @FocusState private var invitationFocused: Bool
    @State private var connection: DesktopConnection?
    @State private var invalidAddress = false
    @State private var choosingMapArea: DesktopKitConnection.Part?
    @State private var transferID: UUID?
    @State private var householdCopy: DesktopHouseholdFiles.SharedCopy?
    @State private var showingDesktopNotes = false
    @State private var showingDesktopPlaces = false

    var body: some View {
        Form {
            desktopDiscovery
            Section {
                if let selectedKit {
                    LabeledContent("Selected desktop kit", value: selectedKit.name)
                        .accessibilityIdentifier("desktop-discovery-selected")
                    Button("Use invitation address instead") { self.selectedKit = nil }
                        .disabled(operation != nil)
                }
                TextField("Desktop invitation link", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .accessibilityIdentifier("desktop-invitation")
                    .focused($invitationFocused)
                Button("Connect and copy files", action: connect)
                    .disabled(operation != nil || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    Button("Scan invitation QR code", systemImage: "qrcode.viewfinder") { showingScanner = true }
                        .disabled(operation != nil)
                }
                if selectedKit == nil {
                    Button("Open desktop kit") {
                        if let url = Self.localURL(from: address) {
                            connection = DesktopConnection(url: url)
                        } else {
                            invalidAddress = true
                        }
                    }
                    .disabled(operation != nil || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } footer: {
                Text("On the computer running Tinfoil Kit, open Share with family. Scan its QR code or paste the pairing link from the QR code while connected to the same Wi-Fi.")
            }
            if let catalog {
                Section(catalog.name) {
                    Button("Review household data", systemImage: "house") { reviewHousehold() }
                        .disabled(operation != nil)
                    Button("Edit desktop notes", systemImage: "square.and.pencil") { showingDesktopNotes = true }
                        .disabled(operation != nil)
                    Button("Edit desktop places", systemImage: "mappin.and.ellipse") { showingDesktopPlaces = true }
                        .disabled(operation != nil)
                    ForEach(catalog.books, id: \.id) { part in
                        ForEach(part.files, id: \.path) { asset in
                            copyButton(part.title, asset: asset)
                        }
                    }
                    if let map = catalog.map {
                        ForEach(map.files, id: \.path) { asset in
                            copyButton("Copy desktop basemap", asset: asset)
                        }
                        if !map.mapAreas.isEmpty {
                            Button("Choose a smaller map area", systemImage: "map") { choosingMapArea = map }
                                .disabled(operation != nil)
                        }
                    }
                }
            }
            if operation != nil {
                Section {
                    if let progress { ProgressView("Copying file", value: progress) }
                    else { ProgressView() }
                    Button("Cancel", role: .cancel) { operation?.cancel() }
                }
            }
            if let message { Text(message).accessibilityIdentifier("desktop-connection-message") }
        }
        .navigationTitle("Desktop kit")
        .alert("Check the invitation link", isPresented: $invalidAddress) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Enter a Tinfoil Kit link for a private home-network address.")
        }
        .sheet(isPresented: $showingScanner) {
            NavigationStack {
                InvitationQRScanner { result in
                    showingScanner = false
                    switch result {
                    case let .success(link):
                        address = link
                        connect()
                    case .failure:
                        message = "The camera couldn’t scan the invitation. Paste the link to connect."
                    }
                }
                .ignoresSafeArea()
                .navigationTitle("Scan desktop invitation")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingScanner = false }
                    }
                }
            }
        }
        .onAppear(perform: updateDiscovery)
        .onChange(of: scenePhase) { updateDiscovery() }
        .onDisappear {
            discovery.stop()
            operation?.cancel()
        }
        .sheet(item: $connection) { connection in
            DesktopBrowser(url: connection.url)
                .ignoresSafeArea()
        }
        .sheet(item: $choosingMapArea) { part in
            DesktopMapAreaPicker(areas: part.mapAreas, home: household.snapshot.home?.coordinate,
                                 initialCoordinate: MapPosition(lastMapPosition)?.coordinate) { bounds, name in
                copyArea(part, bounds: bounds, name: name)
            }
        }
        .sheet(isPresented: Binding(
            get: { householdCopy != nil },
            set: { if !$0 { householdCopy = nil } }
        )) {
            if let householdCopy {
                DesktopHouseholdReview(copy: householdCopy) { next in
                    guard household.snapshot == householdCopy.before else {
                        message = "Household data changed. Review the desktop copy again to apply it."
                        return
                    }
                    do {
                        try household.restore(next)
                        message = "Desktop data added to Household."
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
        }
        .sheet(isPresented: $showingDesktopNotes) {
            if let kit { DesktopNotesEditor(kit: kit) }
        }
        .sheet(isPresented: $showingDesktopPlaces) {
            if let kit { DesktopPlacesEditor(kit: kit, phoneHome: household.snapshot.home) }
        }
    }

    @ViewBuilder
    private var desktopDiscovery: some View {
        Section {
            if findingKits {
                switch discovery.state {
                case .starting: ProgressView("Looking for desktop kits")
                case .browsing where discovery.kits.isEmpty:
                    Text("Looking for desktop kits on this network.").foregroundStyle(.secondary)
                case .waiting: Text("Waiting for a local network.").foregroundStyle(.secondary)
                case .permissionDenied:
                    Text("Allow Local Network access for Tinfoil Kit in Settings to find desktop kits.")
                        .foregroundStyle(.secondary)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                case .failed:
                    Text("Couldn’t search this network.").foregroundStyle(.secondary)
                    Button("Search again") { discovery.start() }
                case .idle, .browsing:
                    EmptyView()
                }
                ForEach(discovery.kits) { kit in
                    Button {
                        selectedKit = kit
                        message = nil
                    } label: {
                        Label(kit.name, systemImage: selectedKit?.id == kit.id ? "checkmark.circle" : "desktopcomputer")
                    }
                    .accessibilityIdentifier("desktop-discovery-kit")
                    .accessibilityAddTraits(selectedKit?.id == kit.id ? .isSelected : [])
                    .disabled(operation != nil)
                }
                Button("Stop searching") {
                    findingKits = false
                    selectedKit = nil
                    discovery.stop()
                }
                .disabled(operation != nil)
            } else {
                Button("Find desktop kits", systemImage: "magnifyingglass") {
                    findingKits = true
                    updateDiscovery()
                }
                .accessibilityIdentifier("desktop-discovery-start")
                .disabled(operation != nil)
            }
        } header: {
            Text("Nearby desktop kits")
        } footer: {
            if findingKits {
                Text("These names come from nearby computers. Use the kit’s pairing QR code to verify its identity.")
            }
        }
    }

    private func updateDiscovery() {
        if scenePhase == .active && findingKits {
            discovery.start()
        } else {
            discovery.stop()
        }
    }

    private func connect() {
        guard operation == nil else { return }
        invitationFocused = false
        let invitation: DesktopKitConnection.Invitation
        do {
            invitation = try DesktopKitConnection.Invitation(address)
        } catch {
            message = error.localizedDescription
            return
        }
        let selected = selectedKit
        kit = nil
        catalog = nil
        message = nil
        operation = Task {
            defer { operation = nil }
            do {
                let resolvedAddress: URL? = if let selected { try await discovery.resolve(selected) } else { nil }
                try Task.checkCancellation()
                let connection = try await DesktopKitConnection.pair(invitation: invitation, discoveredAddress: resolvedAddress)
                let files = try await connection.catalog()
                try Task.checkCancellation()
                kit = connection
                catalog = files
                address = ""
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func copyButton(_ title: String, asset: DesktopKitConnection.Asset) -> some View {
        Button {
            copy(asset)
        } label: {
            LabeledContent(title, value: asset.bytes.formatted(.byteCount(style: .file)))
        }
        .disabled(operation != nil)
    }

    private func reviewHousehold() {
        guard operation == nil, let kit else { return }
        let current = household.snapshot
        message = nil
        operation = Task {
            defer { operation = nil }
            do {
                let copy = try await kit.householdCopy(current: current)
                try Task.checkCancellation()
                if copy.hasChanges {
                    householdCopy = copy
                } else {
                    message = "The desktop kit has no new household data to copy."
                }
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func copy(_ asset: DesktopKitConnection.Asset) {
        guard let kit else { return }
        startCopy(asset: asset) { directory, progress in
            let file = directory.appendingPathComponent(asset.filename)
            try await kit.download(asset, to: file) { received, total in
                if total > 0 { progress(Double(received) / Double(total)) }
            }
            return file
        }
    }

    private func copyArea(_ part: DesktopKitConnection.Part, bounds: RoutingPack.Bounds, name: String) {
        guard let kit else { return }
        let title = name.replacingOccurrences(of: "/", with: "-")
        startCopy(mapArea: true) { directory, progress in
            let file = directory.appendingPathComponent(title + ".pmtiles")
            try await kit.copyMapArea(part, bounds: bounds, to: file, progress: progress)
            return file
        }
    }

    private func startCopy(
        mapArea: Bool = false,
        asset: DesktopKitConnection.Asset? = nil,
        retrieve: @escaping (URL, @escaping @Sendable (Double) -> Void) async throws -> URL
    ) {
        guard operation == nil else { return }
        message = nil
        progress = 0
        let id = UUID()
        transferID = id
        operation = Task {
            defer {
                operation = nil
                progress = nil
                transferID = nil
            }
            let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                let file = try await retrieve(directory) { fraction in
                    Task { @MainActor in
                        if transferID == id, let current = progress { progress = max(current, fraction) }
                    }
                }
                try Task.checkCancellation()
                if file.pathExtension == "pmtiles" {
                    let map = try await MapStorage().importMap(from: file, movingSource: true)
                    if mapArea {
                        let span = max(map.maxLongitude - map.minLongitude, map.maxLatitude - map.minLatitude)
                        let zoom = min(Double(map.maxZoom), max(0, log2(180 / span)))
                        lastMapPosition = MapPosition(coordinate: map.center, zoom: zoom).encoded
                    }
                    NotificationCenter.default.post(name: .desktopBasemapImported, object: nil)
                    message = mapArea ? "Selected area added to Map." : "Basemap added to Map."
                } else {
                    try await importBook(file, asset: asset)
                }
            } catch where Task.isCancelled {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func importBook(_ file: URL, asset: DesktopKitConnection.Asset?) async throws {
        if let asset, let pack = PackCatalog.entries.map(\.pack).first(where: {
            $0.sha256 == asset.sha256 && $0.sizeEstimate == asset.bytes
        }) {
            _ = try await library.installDownloadedPublishedPack(pack, from: file)
        } else {
            _ = try await library.importDownloadedArchive(from: file)
        }
        await onImport()
        message = "Book added to Library."
    }

    private static func localURL(from address: String) -> URL? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil else { return nil }
        let components = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = components.compactMap { UInt8($0) }
        let privateIP = components.count == 4 && octets.count == 4 && (
            octets[0] == 10
            || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 169 && octets[1] == 254)
            || (octets[0] == 100 && (64...127).contains(octets[1]))
        )
        let localName = [".local", ".lan", ".home", ".internal", ".home.arpa"].contains { host.hasSuffix($0) }
        return privateIP || localName ? parts.url : nil
    }

    private struct DesktopConnection: Identifiable {
        let id = UUID()
        let url: URL
    }
}

private struct DesktopNotesEditor: View {
    let kit: DesktopKitConnection

    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var base: DesktopKitConnection.SharedNotes?
    @State private var conflict: DesktopKitConnection.SharedNotes?
    @State private var draft = ""
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    @State private var saved = false
    @State private var confirmingDiscard = false

    private var hasDraft: Bool {
        base.map { !$0.matches(draft) } ?? false
    }

    var body: some View {
        NavigationStack {
            Form {
                if loading {
                    ProgressView("Reading desktop notes")
                } else if base != nil {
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
                        TextEditor(text: $draft)
                            .frame(minHeight: 150)
                            .focused($editing)
                            .accessibilityLabel("Desktop notes")
                            .privacySensitive()
                            .disabled(saving)
                    } footer: {
                        Text("Save to update the paired desktop kit. Its host must allow family editing.")
                    }
                } else {
                    Button("Try again") { Task { await load() } }
                }
                if saving { ProgressView("Saving desktop notes") }
                if let error { Text(error).foregroundStyle(.secondary) }
                if saved && !hasDraft { Label("Saved to desktop kit", systemImage: "checkmark.circle") }
            }
            .navigationTitle("Desktop notes")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        if hasDraft { confirmingDiscard = true }
                        else { dismiss() }
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!hasDraft || conflict != nil || saving)
                }
            }
            .confirmationDialog("Discard your desktop notes draft?", isPresented: $confirmingDiscard,
                                titleVisibility: .visible) {
                Button("Discard draft", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(saving || hasDraft)
        .task { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let notes = try await kit.sharedNotes()
            base = notes
            draft = notes.text
        } catch where Task.isCancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() async {
        guard !saving, conflict == nil, let base, hasDraft else { return }
        editing = false
        error = nil
        saved = false
        saving = true
        defer { saving = false }
        do {
            switch try await kit.saveSharedNotes(draft, basedOn: base) {
            case .saved(let notes):
                self.base = notes
                draft = notes.text
                saved = true
            case .conflict(let notes):
                conflict = notes
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func resolve(_ notes: DesktopKitConnection.SharedNotes, keepDraft: Bool) {
        base = notes
        conflict = nil
        if !keepDraft { draft = notes.text }
    }
}

private struct DesktopHouseholdReview: View {
    let copy: DesktopHouseholdFiles.SharedCopy
    let onImport: (HouseholdSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var includeNotes = true
    @State private var includeHome = true
    @State private var includePins = true

    private var hasSelection: Bool {
        (includeNotes && copy.notes != nil) || (includeHome && copy.home != nil) || (includePins && !copy.pins.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let notes = copy.notes {
                    Section {
                        Toggle(copy.before.notes.isEmpty ? "Copy notes" : "Replace phone notes", isOn: $includeNotes)
                        DisclosureGroup("Preview desktop notes") {
                            Text(notes).textSelection(.enabled).privacySensitive()
                        }
                    }
                }
                if let home = copy.home {
                    Section {
                        Toggle(copy.before.home == nil ? "Copy Home" : "Update phone Home", isOn: $includeHome)
                        place(home)
                    }
                }
                if !copy.pins.isEmpty {
                    Section {
                        Toggle("Add or update pins", isOn: $includePins)
                        DisclosureGroup {
                            ForEach(copy.pins, content: place)
                        } label: {
                            Text("Preview pins (\(copy.pins.count))")
                        }
                    } footer: {
                        Text("Pins missing from the desktop kit stay on this phone.")
                    }
                }
            }
            .navigationTitle("Copy household data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import selected") {
                        onImport(copy.applying(notes: includeNotes, home: includeHome, pins: includePins))
                        dismiss()
                    }
                    .disabled(!hasSelection)
                }
            }
        }
    }

    private func place(_ place: HouseholdPlace) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(place.name)
            Text(place.coordinateText).foregroundStyle(.secondary)
            if !place.note.isEmpty { Text(place.note).foregroundStyle(.secondary) }
        }
        .privacySensitive()
    }
}

private struct DesktopBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}


extension Notification.Name {
    static let desktopBasemapImported = Notification.Name("desktopBasemapImported")
}
