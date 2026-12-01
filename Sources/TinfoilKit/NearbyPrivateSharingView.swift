import CryptoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
import ZIMArchive

@MainActor
struct NearbyPrivateSendView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var archives: [InstalledArchive] = []
    @State private var selection: UUID?
    @State private var preparing: Task<Void, Never>?
    @State private var sending: Task<Void, Never>?
    @State private var session: NearbyPrivateSenderSession?
    @State private var mayShare = false
    @State private var progress: Double?
    @State private var message: String?
    @State private var loaded = false
    @State private var outgoingFolder: URL?
    private let text: NearbySharedText?
    private let library = NearbyPrivateLibrary()

    init(text: NearbySharedText? = nil) { self.text = text }

    var body: some View {
        Form {
            if let session {
                invitationSection(session)
            } else if sending != nil {
                ProgressView("Ending transfer")
            } else if let text, preparing == nil {
                Section {
                    LabeledContent("Selected item", value: text.title)
                    NearbyInvitationInput(scanTitle: "Scan receiver QR code") { link in
                        prepare(text, receiverLink: link)
                    }
                } footer: {
                    Text(text.kind == .onlineAnswer
                         ? "Ask the other person to select Receive an online answer in Nearby."
                         : "Ask the other person to select Receive saved Ask content in Nearby.")
                }
            } else if !loaded || preparing != nil {
                ProgressView(preparing == nil ? "Loading imported archives" : "Preparing the offer")
            } else if archives.isEmpty {
                Text("Import an archive from Files to offer it here.")
            } else {
                Section {
                    Picker("Imported archive", selection: $selection) {
                        Text("Choose an archive").tag(UUID?.none)
                        ForEach(archives) { archive in
                            Text(NearbyPrivateLibrary.displayTitle(archive.title)).tag(Optional(archive.id))
                        }
                    }
                    if let selection, let selected = archives.first(where: { $0.id == selection }) {
                        Text(selected.byteCount.formatted(.byteCount(style: .file)))
                            .foregroundStyle(.secondary)
                        NearbyInvitationInput(scanTitle: "Scan receiver QR code") { link in
                            prepare(selected, receiverLink: link)
                        }
                    }
                } header: {
                    Text("Archive to offer")
                } footer: {
                    Text("Ask the other person to open Receive a private archive and show their pairing code.")
                }
            }
            if let message { Text(message) }
        }
        .modifier(PrivateTransferWake(active: preparing != nil || (sending != nil && session != nil)))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(text == nil ? "Offer an archive" : "Offer saved content")
        .task { if text == nil { await load() } }
        .onChange(of: scenePhase) { if scenePhase == .background { cancel() } }
        .onDisappear { cancel() }
    }

    private func invitationSection(_ session: NearbyPrivateSenderSession) -> some View {
        Section {
            NearbyPairingCode(invitation: session.invitation, label: "Sender pairing QR code")
            LabeledContent(text == nil ? "Archive" : "Saved content", value: session.offer.title)
            LabeledContent("Size", value: Int64(session.offer.byteCount).formatted(.byteCount(style: .file)))
            if let progress {
                ProgressView(progress < 1 ? "Sending item" : "Waiting for verification", value: progress)
            }
            Toggle(text == nil ? "I have permission to share this archive" : "I have permission to share the selected content",
                   isOn: $mayShare)
                .disabled(sending != nil)
            Button(text == nil ? "Offer this archive" : "Offer selected content") { send(session) }
                .disabled(!mayShare || sending != nil)
            Button("Cancel offer", role: .cancel) { cancel() }
        } header: {
            Text("Pair with the recipient")
        } footer: {
            Text("Have the recipient scan your code. Keep both phones on these screens. The recipient reviews the offer before receiving the item.")
        }
    }

    private func load() async {
        do { archives = try await library.shareableArchives() }
        catch { message = error.localizedDescription }
        loaded = true
    }

    private struct Prepared {
        let offer: NearbyPrivateOffer
        let file: URL
        var folder: URL?
    }

    private func prepare(_ archive: InstalledArchive, receiverLink: String) {
        prepare(receiverLink: receiverLink, kind: .archive) {
            let file = try await library.prepare(archive)
            guard let bytes = Int(exactly: file.byteCount),
                  let offer = NearbyPrivateOffer(title: file.title, byteCount: bytes, sha256: file.digest) else {
                throw NearbyPrivateTransferError.changedSource
            }
            return Prepared(offer: offer, file: file.file)
        }
    }

    private func prepare(_ text: NearbySharedText, receiverLink: String) {
        let kind: NearbyPrivateOffer.Kind = switch text.kind {
        case .ask: .ask
        case .web: .web
        case .onlineAnswer: .onlineAnswer
        }
        prepare(receiverLink: receiverLink, kind: kind) {
            let bytes = try text.encoded()
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard let offer = NearbyPrivateOffer(title: text.title, byteCount: bytes.count, sha256: digest, kind: kind) else {
                throw NearbyPrivateTransferError.changedSource
            }
            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let folder = NearbyPrivateReceiverSession.appStagingDirectory.appendingPathComponent(id, isDirectory: true)
            let file = folder.appendingPathComponent("offer.json")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var excluded = folder
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try excluded.setResourceValues(values)
                try bytes.write(to: file, options: [.atomic, .completeFileProtection])
                return Prepared(offer: offer, file: file, folder: folder)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
    }

    private func prepare(receiverLink: String, kind: NearbyPrivateOffer.Kind,
                         makeOffer: @escaping () async throws -> Prepared) {
        guard preparing == nil, sending == nil,
              let invitation = NearbyPrivateInvitation(link: receiverLink), invitation.role == .receiver,
              invitation.version == kind.version else {
            message = switch kind.version {
            case .archive: "Use the receiving phone’s private archive pairing code."
            case .savedText: "Use the pairing code from Receive saved Ask content."
            case .onlineAnswer: "Use the pairing code from Receive an online answer."
            }
            return
        }
        message = nil
        preparing = Task {
            defer { preparing = nil }
            do {
                let prepared = try await makeOffer()
                var keep = false
                defer {
                    if !keep, let folder = prepared.folder { try? FileManager.default.removeItem(at: folder) }
                }
                try Task.checkCancellation()
                session = try NearbyPrivateSenderSession(receiver: invitation, offer: prepared.offer,
                                                         source: prepared.file) { event in
                    switch event {
                    case let .progress(bytes, total):
                        progress = Double(bytes) / Double(total)
                    case .completed:
                        message = "The recipient saved the item."
                    case .declined:
                        message = "The recipient declined the offer."
                    case let .failed(reason):
                        message = reason
                    case .waiting:
                        break
                    }
                }
                outgoingFolder = prepared.folder
                keep = true
                mayShare = false
            } catch is CancellationError {
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func send(_ session: NearbyPrivateSenderSession) {
        guard mayShare, sending == nil else { return }
        progress = nil
        message = "Waiting for the recipient to accept."
        sending = Task {
            defer {
                sending = nil
                progress = nil
                removeOutgoingFile()
            }
            do {
                try await session.send()
                if !Task.isCancelled {
                    self.session = nil
                    mayShare = false
                }
            } catch is CancellationError {
            } catch {
                self.session = nil
                mayShare = false
                message = error.localizedDescription
            }
        }
    }

    private func cancel() {
        preparing?.cancel()
        sending?.cancel()
        session?.cancel()
        session = nil
        mayShare = false
        progress = nil
        message = nil
        if sending == nil { removeOutgoingFile() }
    }

    private func removeOutgoingFile() {
        if let outgoingFolder { try? FileManager.default.removeItem(at: outgoingFolder) }
        outgoingFolder = nil
    }
}

@MainActor
struct NearbyPrivateReceiveView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var flow: NearbyPrivateReceiveFlow

    init(version: NearbyPrivateInvitation.Version = .archive) {
        _flow = StateObject(wrappedValue: NearbyPrivateReceiveFlow(version: version))
    }

    var body: some View {
        Form {
            if let session = flow.session {
                Section {
                    if !flow.senderPinned {
                        NearbyPairingCode(invitation: session.invitation, label: "Receiver pairing QR code")
                        NearbyInvitationInput(scanTitle: "Scan sender QR code", onLink: flow.pinSender)
                    } else if let offer = flow.offer {
                        LabeledContent(flow.version == .archive ? "Offered archive" : "Offered content", value: offer.title)
                        LabeledContent("Size", value: Int64(offer.byteCount).formatted(.byteCount(style: .file)))
                        Button(flow.version == .archive ? "Accept archive" : "Accept saved content") { flow.resolve(true) }
                        Button("Decline offer", role: .destructive) { flow.resolve(false) }
                    } else if let progress = flow.progress {
                        ProgressView(progress < 1 ? "Receiving item" : "Verifying and saving", value: progress)
                    }
                    Button("Cancel receiving", role: .cancel) { flow.cancel() }
                } footer: {
                    Text(flow.senderPinned
                         ? "Accept an offer only if you trust the person on the paired phone."
                         : "Show your code to the sender, then scan the code on their phone.")
                }
            } else {
                Button("Start receiving", systemImage: "qrcode", action: flow.start)
            }
            if let message = flow.message { Text(message) }
            if flow.version != .archive {
                NavigationLink("Received from nearby") { NearbyReceivedTextList() }
            }
        }
        .modifier(PrivateTransferWake(active: flow.progress != nil))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(title)
        .onChange(of: scenePhase) { if scenePhase == .background { flow.cancel() } }
        .onDisappear { flow.cancel() }
    }

    private var title: String {
        switch flow.version {
        case .archive: "Receive an archive"
        case .savedText: "Receive saved Ask content"
        case .onlineAnswer: "Receive an online answer"
        }
    }
}

@MainActor
private final class NearbyPrivateReceiveFlow: ObservableObject {
    let version: NearbyPrivateInvitation.Version
    @Published private(set) var session: NearbyPrivateReceiverSession?
    @Published private(set) var senderPinned = false
    @Published private(set) var offer: NearbyPrivateOffer?
    @Published private(set) var progress: Double?
    @Published private(set) var message: String?
    private var decision: CheckedContinuation<Bool, Never>?
    private let library = NearbyPrivateLibrary()

    init(version: NearbyPrivateInvitation.Version) { self.version = version }

    func start() {
        guard session == nil else { return }
        message = nil
        do {
            session = try NearbyPrivateReceiverSession(directory: NearbyPrivateReceiverSession.appStagingDirectory,
                                                        version: version, approve: { [weak self] offer in
                guard let self else { return false }
                return await self.approve(offer)
            }, install: { [library] offer, file in
                if offer.kind == .archive {
                    try await library.install(from: file, title: offer.title, digest: offer.sha256)
                } else {
                    guard let kind = NearbySharedText.Kind(rawValue: offer.kind.rawValue) else {
                        throw NearbyPrivateTransferError.invalidMessage
                    }
                    try await NearbySharedTextStore.shared.install(from: file, digest: offer.sha256, kind: kind,
                                                                   expectedTitle: offer.title)
                    NotificationCenter.default.post(name: .nearbySharedTextChanged, object: nil)
                }
            }, event: { [weak self] event in
                self?.update(event)
            })
        } catch {
            message = error.localizedDescription
        }
    }

    func pinSender(_ link: String) {
        guard let session, let invitation = NearbyPrivateInvitation(link: link), invitation.role == .sender else {
            message = "Use the pairing code shown on the sending phone."
            return
        }
        do {
            try session.pinSender(invitation)
            senderPinned = true
            message = "Waiting for an offer from the paired phone."
        } catch {
            message = error.localizedDescription
        }
    }

    private func approve(_ offer: NearbyPrivateOffer) async -> Bool {
        guard decision == nil, session != nil else { return false }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, session != nil else {
                    continuation.resume(returning: false)
                    return
                }
                decision = continuation
                self.offer = offer
                message = nil
            }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.resolve(false) }
        }
    }

    func resolve(_ accepted: Bool) {
        let pending = decision
        decision = nil
        offer = nil
        pending?.resume(returning: accepted)
        if accepted { progress = 0 }
    }

    func cancel() {
        resolve(false)
        let activeSession = session
        session = nil
        activeSession?.cancel()
        senderPinned = false
        progress = nil
        message = nil
    }

    private func update(_ event: NearbyPrivateEvent) {
        switch event {
        case let .progress(bytes, total):
            progress = Double(bytes) / Double(total)
        case .completed:
            cancel()
            message = version == .archive ? "The archive is in Library." : "Saved in Received from nearby."
        case .declined:
            cancel()
            message = "You declined the offer."
        case let .failed(reason):
            cancel()
            message = reason
        case .waiting:
            break
        }
    }
}

@MainActor
private struct PrivateTransferWake: ViewModifier {
    let active: Bool
    @State private var wasDisabled: Bool?

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { setAwake(active) }
            .onDisappear { setAwake(false) }
    }

    private func setAwake(_ awake: Bool) {
        if awake, wasDisabled == nil {
            wasDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        } else if !awake, let wasDisabled {
            UIApplication.shared.isIdleTimerDisabled = wasDisabled
            self.wasDisabled = nil
        }
    }
}

private struct NearbyPairingCode: View {
    let invitation: NearbyPrivateInvitation
    let label: String

    var body: some View {
        if let image = InvitationQRImage.make(invitation.link) {
            Image(image, scale: 1, label: Text(label))
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 180, height: 180)
                .padding(12)
                .background(.white)
                .frame(maxWidth: .infinity)
        }
        Button("Copy pairing link", systemImage: "doc.on.doc") {
            UIPasteboard.general.setItems([[UTType.plainText.identifier: invitation.link]], options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(10 * 60)
            ])
        }
    }

}

private struct NearbyInvitationInput: View {
    let scanTitle: String
    let onLink: (String) -> Void
    @State private var showingScanner = false
    @State private var link = ""
    @State private var scanFailed = false

    var body: some View {
        Group {
            if DataScannerViewController.isAvailable && DataScannerViewController.isSupported {
                Button(scanTitle, systemImage: "qrcode.viewfinder") {
                    scanFailed = false
                    showingScanner = true
                }
            }
            DisclosureGroup("Enter pairing link") {
                TextField("Pairing link", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .privacySensitive()
                Button("Use pairing link", action: useEnteredLink)
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if scanFailed { Text("The camera couldn’t scan the code. Enter the pairing link instead.") }
        }
        .sheet(isPresented: $showingScanner) {
            NavigationStack {
                InvitationQRScanner { result in
                    showingScanner = false
                    switch result {
                    case let .success(value): onLink(value)
                    case .failure: scanFailed = true
                    }
                }
                .ignoresSafeArea()
                .navigationTitle(scanTitle)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingScanner = false }
                    }
                }
            }
        }
    }

    private func useEnteredLink() {
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        link = ""
        onLink(value)
    }
}

extension NearbyPrivateReceiverSession {
    static var appStagingDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("NearbyPrivate", isDirectory: true)
    }
}
