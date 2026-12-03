import CryptoKit
import Foundation
import Network
import SwiftSoup
import SwiftUI
import ZIMArchive

struct HouseholdShareView: View {
    let snapshot: HouseholdSnapshot
    let household: HouseholdStore
    let prepareFamilyEditing: () throws -> Void
    let appendGuestNote: (String) throws -> Void
    let saveGuestPin: (HouseholdPlace) throws -> Void
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = HouseholdShareSession()
    @State private var includeNotes = false
    @State private var includeHome = false
    @State private var includePins = false
    @State private var includeDirections = false
    @State private var selectedReferenceIDs: Set<String> = []
    @State private var starterBookAvailable = false
    @State private var includeStarterBook = false
    @State private var weatherBookAvailable = false
    @State private var includeWeatherBook = false
    @State private var hostAnswersEnabled = false
    @State private var acceptGuestNotes = false
    @State private var acceptGuestPins = false
    @State private var allowFamilyEditing = false
    @State private var familyEditingError: String?
    @State private var proposalError: String?
    @State private var publicReferences: [HouseholdSharePublicReference] = []
    @State private var referenceRevision = 0
    @State private var guestName = ""
    @FocusState private var editingGuestName: Bool
    @State private var confirmingRemoveAll = false

    var body: some View {
        Form {
            Section {
                Toggle("Notes", isOn: $includeNotes).disabled(session.running || (!hasNotes && !canAcceptGuestProposals))
                if snapshot.home != nil { Toggle("Home location", isOn: $includeHome).disabled(session.running) }
                Toggle("Saved pins", isOn: $includePins)
                    .disabled(session.running || (snapshot.pins.isEmpty && !canAcceptGuestProposals))
                if includeHome && includePins && snapshot.home != nil && !snapshot.pins.isEmpty {
                    Toggle("Directions from Home to pins", isOn: $includeDirections).disabled(session.running)
                }
                if !hasNotes && snapshot.home == nil && snapshot.pins.isEmpty && publicReferences.isEmpty {
                    Text("Add household information before sharing.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Share household information")
            } footer: {
                if snapshot.home != nil || !snapshot.pins.isEmpty {
                    Text("Guests can save the names and coordinates of shared locations as a GPX file.")
                }
                if includeHome && includePins && includeDirections {
                    Text("Share walking and driving steps for up to the first three pins where installed routing data can calculate a route.")
                }
            }
            if !publicReferences.isEmpty {
                Section("Public references") {
                    ForEach(publicReferences) { reference in
                        Toggle(reference.title, isOn: Binding(
                            get: { selectedReferenceIDs.contains(reference.id) },
                            set: { selected in
                                if selected {
                                    selectedReferenceIDs.insert(reference.id)
                                } else {
                                    selectedReferenceIDs.remove(reference.id)
                                }
                            }
                        ))
                        .disabled(session.running)
                    }
                }
            }
            if starterBookAvailable || weatherBookAvailable {
                Section {
                    if starterBookAvailable {
                        Toggle("Tinfoil Kit Offline Starter", isOn: $includeStarterBook)
                            .disabled(session.running)
                    }
                    if weatherBookAvailable {
                        Toggle("Weather Safety and Radio Directory", isOn: $includeWeatherBook)
                            .disabled(session.running)
                    }
                } header: {
                    Text("Complete books")
                } footer: {
                    Text("Guests can browse and search the selected books in their browser.")
                }
            }
            if LibraryAnswer.isAvailable {
                Section {
                    Toggle("Answer guests with the offline model", isOn: $hostAnswersEnabled)
                        .disabled(session.running || !hasAnswerSources)
                } footer: {
                    Text("Guests can choose to send a question to this phone. Answers use the public references and books you share. Questions aren’t saved.")
                }
            }
            Section {
                Toggle("Allow guests to send notes", isOn: $acceptGuestNotes)
                    .disabled(session.running || !canAcceptGuestProposals)
                Toggle("Allow guests to suggest pins", isOn: $acceptGuestPins)
                    .disabled(session.running || !canAcceptGuestProposals)
            } footer: {
                Text("Review each submission on this phone before adding it to Household.")
            }
            Section {
                Toggle("Let family edit shared notes and pins", isOn: Binding(
                    get: { session.running ? session.familyEditingEnabled : allowFamilyEditing },
                    set: setFamilyEditing
                ))
                .disabled(!canEditSharedFields || session.isStarting)
                if let familyEditingError { Text(familyEditingError).foregroundStyle(.secondary) }
            } footer: {
                Text("Turn on to let joined devices change the selected notes and pins directly, including removing shared pins. Notes and pins are kept up to date while editing is on.")
            }
            if let proposal = session.proposal {
                Section("Submission from \(session.guestName(for: proposal.guest))") {
                    switch proposal.value {
                    case let .note(note):
                        Text(note).textSelection(.enabled)
                        Button("Append to household notes") { accept(proposal.value) }
                    case let .pin(pin):
                        Text(pin.name).font(.headline)
                        Text(pin.coordinateText).textSelection(.enabled)
                        if !pin.note.isEmpty { Text(pin.note).textSelection(.enabled) }
                        Button("Add to saved pins") { accept(proposal.value) }
                    }
                    Button("Discard", role: .destructive) {
                        proposalError = nil
                        session.finishProposalReview()
                    }
                    if let proposalError { Text(proposalError).foregroundStyle(.secondary) }
                }
            }
            Section {
                switch session.state {
                case .ready:
                    if session.foundDirections == false {
                        Text("No directions were available from installed routing data.").foregroundStyle(.secondary)
                    }
                    Button("Stop sharing", role: .destructive) { session.stop() }
                case .starting:
                    ProgressView("Preparing local share")
                    Button("Cancel", role: .cancel) { session.stop() }
                case .idle:
                    startSharing
                case .message(let text):
                    Text(text).foregroundStyle(.secondary)
                    startSharing
                }
            } footer: {
                Text("Use a trusted Wi-Fi or Ethernet network. Sharing uses unencrypted HTTP. Someone who can watch local network traffic may read your selection. Keep this screen open for up to 10 minutes.")
            }
            if case .ready = session.state {
                Section {
                    TextField("Device name", text: $guestName)
                        .textInputAutocapitalization(.words)
                        .focused($editingGuestName)
                        .accessibilityIdentifier("household-guest-name")
                        .onSubmit(inviteGuest)
                    Button("Create invitation", systemImage: "person.badge.plus", action: inviteGuest)
                        .disabled(!canInvite)
                    if let notice = session.accessNotice { Text(notice).foregroundStyle(.secondary) }
                } header: {
                    Text("Invite a device")
                } footer: {
                    Text("Create one invitation per device. The guest scans its QR code or opens its link, then taps Join household share.")
                }
                ForEach(session.guests) { guest in
                    guestSection(guest)
                }
                if !session.guests.isEmpty {
                    Section {
                        Button("Remove all devices", role: .destructive) { confirmingRemoveAll = true }
                    }
                }
            }
        }
        .navigationTitle("Share on local network")
        .confirmationDialog("Remove all guest devices?", isPresented: $confirmingRemoveAll, titleVisibility: .visible) {
            Button("Remove all devices", role: .destructive) { session.removeAllGuests() }
        } message: {
            Text("Current guests and unused invitations will lose access. You can create new invitations during this share.")
        }
        .task(id: referenceRevision) {
            let verified = HouseholdSharePublicReference.verified(
                from: NearbyPublicReference.catalogReferences + NearbyPublicWebCatalog.references
            )
            let starter = await Self.starterReferences()
            let weather = await Self.weatherReferences()
            guard !Task.isCancelled else { return }
            publicReferences = verified + starter + weather
            starterBookAvailable = !starter.isEmpty
            if !starterBookAvailable { includeStarterBook = false }
            weatherBookAvailable = !weather.isEmpty
            if !weatherBookAvailable { includeWeatherBook = false }
        }
        .onReceive(PackDownloads.shared.$installedRevision) { _ in referenceRevision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .nearbyPublicWebChanged)) { _ in
            referenceRevision += 1
        }
        .onDisappear { session.stop() }
        .onChange(of: session.running) {
            if !session.running {
                hostAnswersEnabled = false
                includeStarterBook = false
                includeWeatherBook = false
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { session.stop() }
        }
    }

    private var canInvite: Bool {
        let name = guestName.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...80).contains(name.utf8.count) && session.guests.count < HouseholdShareAccess.maximumGuests
    }

    private func inviteGuest() {
        guard canInvite else { return }
        session.invite(name: guestName)
        editingGuestName = false
        guestName = ""
    }

    private func guestSection(_ guest: HouseholdShareServer.Guest) -> some View {
        Section(guest.name) {
            if let link = guest.invitation {
                ShareLink(item: link) {
                    Label("Share invitation", systemImage: "square.and.arrow.up")
                }
                DisclosureGroup("Show QR code") {
                    if let code = InvitationQRImage.make(link.absoluteString) {
                        Image(decorative: code, scale: 1)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 176, height: 176)
                            .padding(12)
                            .background(.white)
                            .accessibilityLabel("Local sharing QR code")
                    }
                }
            } else {
                Label("Joined", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            Button(guest.invitation == nil ? "Remove device" : "Cancel invitation", role: .destructive) {
                session.revokeGuest(guest.id)
            }
            .accessibilityLabel(guest.invitation == nil ? "Remove device \(guest.name)" : "Cancel invitation for \(guest.name)")
        }
    }

    private func accept(_ proposal: HouseholdGuestProposal) {
        do {
            switch proposal {
            case let .note(note): try appendGuestNote(note)
            case let .pin(pin): try saveGuestPin(pin)
            }
            proposalError = nil
            session.finishProposalReview()
        } catch {
            proposalError = error.localizedDescription
        }
    }

    private var hasNotes: Bool { !snapshot.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canAcceptGuestProposals: Bool { household.loadError == nil }
    private var canEditSharedFields: Bool { canAcceptGuestProposals && (includeNotes || includePins) }

    private func setFamilyEditing(_ enabled: Bool) {
        familyEditingError = nil
        if session.running {
            do {
                if enabled { try prepareFamilyEditing() }
                session.setFamilyEditing(enabled)
            } catch { familyEditingError = error.localizedDescription }
        } else {
            allowFamilyEditing = enabled
        }
    }

    static func starterReferences() async -> [HouseholdSharePublicReference] {
        await chapterReferences(
            id: "tinfoil-kit-offline-starter",
            chapters: ["earthquake-safety", "prepare-offline"],
            creditsPath: "license",
            maximumBytes: 128 * 1024,
            referencePrefix: "offline-starter"
        )
    }

    static func weatherReferences() async -> [HouseholdSharePublicReference] {
        await chapterReferences(
            id: "nws-weather-safety",
            chapters: ["tsunami", "flood", "power-recovery", "weather-radio", "wireless-alerts",
                       "tornado", "lightning", "heat", "cold"],
            creditsPath: "credits",
            maximumBytes: 1024 * 1024
        )
    }

    private static func chapterReferences(id: String, chapters: [String], creditsPath: String,
                                          maximumBytes: Int, referencePrefix: String? = nil) async
        -> [HouseholdSharePublicReference] {
        guard let entry = PackCatalog.entries.first(where: {
            $0.pack.id == id && $0.isDefault && $0.allowsArchiveSharing
        }) else { return [] }
        let catalog = NearbyArchiveCatalog(downloads: .shared)
        guard let pin = catalog.pins.first(where: { $0.id == entry.pack.editionKey }),
              pin.byteCount <= maximumBytes, let file = await catalog.source(pin) else { return [] }
        let task = Task.detached {
            extractChapters(from: file, pin: pin, referencePrefix: referencePrefix ?? id, chapters: chapters,
                            creditsPath: creditsPath)
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private nonisolated static func extractChapters(from file: URL, pin: NearbyPublicManifest, referencePrefix: String,
                                                    chapters: [String], creditsPath: String) -> [HouseholdSharePublicReference] {
        guard let input = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? input.close() }
        guard let data = try? input.read(upToCount: pin.byteCount + 1), data.count == pin.byteCount,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == pin.sha256,
              let archive = try? ZIMArchive(fileURL: file) else { return [] }

        func chapterContent(_ chapter: String) -> (ZIMArchive.Resource, Element)? {
            guard let resource = try? archive.resource(at: chapter + ".html"),
                  let html = String(data: resource.data, encoding: .utf8),
                  let document = try? SwiftSoup.parse(html),
                  let main = try? document.select("main").first() else { return nil }
            return (resource, main)
        }

        guard let (_, credits) = chapterContent(creditsPath),
              let license = try? credits.text(), !license.isEmpty else { return [] }
        return chapters.compactMap { chapter in
            guard !Task.isCancelled, let (resource, main) = chapterContent(chapter),
                  let paragraphs = try? main.children().array()
                    .prefix(while: { (try? $0.text()) != "Original agency sources" })
                    .filter({ $0.tagName() == "p" && $0.children().isEmpty() })
                    .map({ try $0.text() }),
                  !paragraphs.isEmpty else { return nil }
            let sourceLinks = (try? main.select("a[href]").array().compactMap { link -> String? in
                let source = try link.attr("href")
                guard source.hasPrefix("https://") else { return nil }
                let label = try link.text()
                return label == source ? source : "\(label)\n\(source)"
            }) ?? []
            let text = ([resource.title] + paragraphs + sourceLinks + [license])
                .joined(separator: "\n\n")
            return HouseholdSharePublicReference(id: referencePrefix + "-" + chapter,
                                                 title: resource.title, text: text,
                                                 quoteParagraphs: Set(1...paragraphs.count))
        }
    }

    private var selectedReferences: [HouseholdSharePublicReference] {
        publicReferences.filter { selectedReferenceIDs.contains($0.id) }
    }

    private var hasAnswerSources: Bool {
        !selectedReferences.isEmpty || sharesStarterBook || sharesWeatherBook
    }

    private var sharesStarterBook: Bool { includeStarterBook && starterBookAvailable }
    private var sharesWeatherBook: Bool { includeWeatherBook && weatherBookAvailable }

    private var startSharing: some View {
        Button("Start sharing", systemImage: "person.2") {
            proposalError = nil
            familyEditingError = nil
            let selected = HouseholdSnapshot(
                notes: includeNotes ? snapshot.notes : "",
                home: includeHome ? snapshot.home : nil,
                pins: includePins ? snapshot.pins : []
            )
            let editor: HouseholdFamilyEditing?
            if canEditSharedFields {
                do {
                    if allowFamilyEditing { try prepareFamilyEditing() }
                    editor = HouseholdFamilyEditing(store: household, snapshot: selected,
                                                     includesNotes: includeNotes, includesPins: includePins,
                                                     enabled: allowFamilyEditing)
                } catch {
                    familyEditingError = error.localizedDescription
                    return
                }
            } else {
                editor = nil
            }
            allowFamilyEditing = false
            session.start(selected, publicReferences: selectedReferences,
               includesDirections: includeHome && includePins && includeDirections,
               acceptsNotes: acceptGuestNotes && canAcceptGuestProposals,
               acceptsPins: acceptGuestPins && canAcceptGuestProposals, editor: editor,
               offersHostAnswers: hostAnswersEnabled && LibraryAnswer.isAvailable && hasAnswerSources,
               sharesStarterBook: sharesStarterBook, sharesWeatherBook: sharesWeatherBook)
        }
        .disabled(!((includeNotes && hasNotes) || (includeHome && snapshot.home != nil) ||
                    (includePins && !snapshot.pins.isEmpty) || hasAnswerSources ||
                    ((acceptGuestNotes || acceptGuestPins) && canAcceptGuestProposals) ||
                    (allowFamilyEditing && canEditSharedFields)))
    }
}

@MainActor
private final class HouseholdShareSession: ObservableObject {
    enum State {
        case idle, starting, ready, message(String)
    }

    struct Submission {
        let guest: UUID
        let value: HouseholdGuestProposal
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var guests: [HouseholdShareServer.Guest] = []
    @Published private(set) var accessNotice: String?
    @Published private(set) var proposal: Submission?
    @Published private(set) var foundDirections: Bool?
    @Published private(set) var familyEditingEnabled = false
    private var server: HouseholdShareServer?
    private var monitor: NWPathMonitor?
    private var startup: Task<Void, Never>?
    private var address: HouseholdShareAddress?
    private var attempt: UUID?
    private var editor: HouseholdFamilyEditing?

    var isStarting: Bool {
        if case .starting = state { return true }
        return false
    }

    var running: Bool {
        switch state {
        case .starting, .ready: true
        default: false
        }
    }

    func start(_ snapshot: HouseholdSnapshot, publicReferences: [HouseholdSharePublicReference],
               includesDirections: Bool, acceptsNotes: Bool, acceptsPins: Bool, editor: HouseholdFamilyEditing?,
               offersHostAnswers: Bool, sharesStarterBook: Bool, sharesWeatherBook: Bool) {
        guard attempt == nil else { return }
        let id = UUID()
        attempt = id
        state = .starting
        self.editor = editor
        familyEditingEnabled = editor?.enabled == true
        startup = Task { [weak self] in
            let directions = includesDirections ? await HouseholdShareDirections.prepare(for: snapshot) : []
            let starter = sharesStarterBook ? await HouseholdGuestBookReader.prepareStarter() : nil
            let weather = sharesWeatherBook ? await HouseholdGuestBookReader.prepare() : nil
            guard let self, self.attempt == id, !Task.isCancelled else { return }
            if (sharesStarterBook && starter == nil) || (sharesWeatherBook && weather == nil) {
                self.end(.message("Could not open all selected books. Check the verified editions in Library."))
                return
            }
            let books = [starter, weather].compactMap { $0 }
            self.foundDirections = includesDirections ? !directions.isEmpty : nil
            let hostAnswer = offersHostAnswers ? HouseholdHostAnswer(references: publicReferences, books: books) { question, passages in
                try await LibraryAnswer.stream(question: question, passages: passages) { _ in }
            } : nil
            let page = HouseholdSharePage(snapshot: snapshot, publicReferences: publicReferences, directions: directions,
                                         acceptsNotes: acceptsNotes, acceptsPins: acceptsPins,
                                         offersHostAnswers: offersHostAnswers, books: books)
            let initialPins = Dictionary(uniqueKeysWithValues: snapshot.pins.map { ($0.id, $0) })
            let familyEditing = editor.map { editor in
                HouseholdShareServer.FamilyEditing(page: {
                    let current = editor.view()
                    let unchangedPositions = Set(current.snapshot.pins.compactMap { pin -> UUID? in
                        guard let initial = initialPins[pin.id], initial.latitude == pin.latitude,
                              initial.longitude == pin.longitude else { return nil }
                        return pin.id
                    })
                    return HouseholdSharePage(snapshot: current.snapshot, publicReferences: publicReferences,
                                              directions: directions.filter { unchangedPositions.contains($0.pinID) },
                                              acceptsNotes: acceptsNotes, acceptsPins: acceptsPins, familyForm: current.form,
                                              offersHostAnswers: offersHostAnswers, books: books)
                }, apply: { editor.apply($0) })
            }
            self.publish(page, familyEditing: familyEditing, hostAnswer: hostAnswer, books: books, attempt: id)
        }
    }

    func setFamilyEditing(_ enabled: Bool) {
        guard case .ready = state, let editor else { return }
        editor.enabled = enabled
        familyEditingEnabled = editor.enabled
    }

    private func publish(_ page: HouseholdSharePage, familyEditing: HouseholdShareServer.FamilyEditing?,
                         hostAnswer: HouseholdHostAnswer?, books: [HouseholdShareBook], attempt id: UUID) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["TFK_TEST_HOUSEHOLD_LOOPBACK"] == "1" {
            pathChanged(HouseholdShareAddress(interface: "lo0", host: "127.0.0.1", address: 0x7f000001, mask: .max),
                        page: page, familyEditing: familyEditing, hostAnswer: hostAnswer, books: books, attempt: id)
            return
        }
        #endif
        // Bound the wait even if path discovery does not report an interface.
        startup = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, self?.attempt == id {
                self?.end(.message("Could not start sharing. Check that this phone is connected to your local network."))
            }
        }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let localAddress = HouseholdShareAddress.local(in: path.availableInterfaces)
            Task { @MainActor in
                self?.pathChanged(localAddress, page: page, familyEditing: familyEditing, hostAnswer: hostAnswer,
                                  books: books, attempt: id)
            }
        }
        monitor.start(queue: DispatchQueue(label: "org.tinfoilkit.share-path"))
    }

    func finishProposalReview() {
        guard let proposal else { return }
        server?.finishProposalReview(for: proposal.guest)
        self.proposal = nil
    }

    func invite(name: String) {
        guard case .ready = state else { return }
        accessNotice = nil
        server?.invite(name: name)
    }

    func revokeGuest(_ id: UUID) {
        if proposal?.guest == id { proposal = nil }
        server?.revokeGuest(id)
    }

    func removeAllGuests() {
        proposal = nil
        server?.removeAllGuests()
    }

    func guestName(for id: UUID) -> String {
        guests.first(where: { $0.id == id })?.name ?? "guest device"
    }

    func stop() {
        end(.idle)
    }

    private func end(_ newState: State) {
        attempt = nil
        startup?.cancel()
        startup = nil
        monitor?.cancel()
        monitor = nil
        editor?.enabled = false
        editor = nil
        familyEditingEnabled = false
        server?.stop()
        server = nil
        address = nil
        guests = []
        accessNotice = nil
        proposal = nil
        foundDirections = nil
        state = newState
    }

    private func pathChanged(_ next: HouseholdShareAddress?, page: HouseholdSharePage,
                             familyEditing: HouseholdShareServer.FamilyEditing?, hostAnswer: HouseholdHostAnswer?,
                             books: [HouseholdShareBook], attempt: UUID) {
        guard self.attempt == attempt else { return }
        if let address {
            if next != address {
                end(.message("Sharing stopped because the local network changed."))
            }
            return
        }
        guard let next else { return }
        do {
            let server = try HouseholdShareServer(address: next, page: page, familyEditing: familyEditing,
                                                  hostAnswer: hostAnswer, books: books) { [weak self] event in
                DispatchQueue.main.async { [weak self] in self?.receive(event, attempt: attempt) }
            }
            address = next
            self.server = server
            server.start()
        } catch {
            end(.message(error.localizedDescription))
        }
    }

    private func receive(_ event: HouseholdShareServer.Event, attempt: UUID) {
        guard self.attempt == attempt else { return }
        switch event {
        case .listening:
            startup?.cancel()
            startup = nil
            state = .ready
        case let .roster(updated):
            guests = updated
            if let proposal, !updated.contains(where: { $0.id == proposal.guest }) { self.proposal = nil }
        case let .notice(message):
            accessNotice = message
        case let .proposal(guest, incoming):
            if guests.contains(where: { $0.id == guest }) { proposal = Submission(guest: guest, value: incoming) }
        case let .failed(error):
            end(.message(error))
        case .expired:
            end(.message("The local share expired."))
        }
    }
}
