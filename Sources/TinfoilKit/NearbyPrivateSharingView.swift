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
    private let library = NearbyPrivateLibrary()

    var body: some View {
        Form {
            if let session {
                invitationSection(session)
            } else if !loaded || preparing != nil {
                ProgressView(preparing == nil ? "Loading imported archives" : "Checking archive")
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
        .navigationTitle("Offer an archive")
        .task { await load() }
        .onChange(of: scenePhase) { if scenePhase == .background { cancel() } }
        .onDisappear { cancel() }
    }

    private func invitationSection(_ session: NearbyPrivateSenderSession) -> some View {
        Section {
            NearbyPairingCode(invitation: session.invitation, label: "Sender pairing QR code")
            LabeledContent("Archive", value: session.offer.title)
            LabeledContent("Size", value: Int64(session.offer.byteCount).formatted(.byteCount(style: .file)))
            if let progress {
                ProgressView(progress < 1 ? "Sending archive" : "Waiting for verification", value: progress)
            }
            Toggle("I have permission to share this archive", isOn: $mayShare)
                .disabled(sending != nil)
            Button("Offer this archive") { send(session) }
                .disabled(!mayShare || sending != nil)
            Button("Cancel offer", role: .cancel) { cancel() }
        } header: {
            Text("Pair with the recipient")
        } footer: {
            Text("Have the recipient scan your code. Then offer the archive while both phones stay on these screens. The recipient reviews the offer before any archive bytes are sent.")
        }
    }

    private func load() async {
        do { archives = try await library.shareableArchives() }
        catch { message = error.localizedDescription }
        loaded = true
    }

    private func prepare(_ archive: InstalledArchive, receiverLink: String) {
        guard preparing == nil, let invite = NearbyPrivateInvitation(link: receiverLink), invite.role == .receiver else {
            message = "Use the pairing code shown on the receiving phone."
            return
        }
        message = nil
        preparing = Task {
            defer { preparing = nil }
            do {
                let file = try await library.prepare(archive)
                try Task.checkCancellation()
                guard let bytes = Int(exactly: file.byteCount),
                      let offer = NearbyPrivateOffer(title: file.title, byteCount: bytes, sha256: file.digest) else {
                    message = "This archive could not be prepared for sharing."
                    return
                }
                session = try NearbyPrivateSenderSession(receiver: invite, offer: offer, source: file.file) { event in
                    switch event {
                    case let .progress(bytes, total):
                        progress = Double(bytes) / Double(total)
                    case .completed:
                        message = "The recipient installed the archive."
                    case .declined:
                        message = "The recipient declined the offer."
                    case let .failed(reason):
                        message = reason
                    case .waiting:
                        break
                    }
                }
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
    }
}

@MainActor
struct NearbyPrivateReceiveView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var flow = NearbyPrivateReceiveFlow()

    var body: some View {
        Form {
            if let session = flow.session {
                Section {
                    if !flow.senderPinned {
                        NearbyPairingCode(invitation: session.invitation, label: "Receiver pairing QR code")
                        NearbyInvitationInput(scanTitle: "Scan sender QR code", onLink: flow.pinSender)
                    } else if let offer = flow.offer {
                        LabeledContent("Offered archive", value: offer.title)
                        LabeledContent("Size", value: Int64(offer.byteCount).formatted(.byteCount(style: .file)))
                        Button("Accept archive") { flow.resolve(true) }
                        Button("Decline archive", role: .destructive) { flow.resolve(false) }
                    } else if let progress = flow.progress {
                        ProgressView(progress < 1 ? "Receiving archive" : "Verifying and installing", value: progress)
                    }
                    Button("Cancel receiving", role: .cancel) { flow.cancel() }
                } footer: {
                    Text(flow.senderPinned
                         ? "The archive comes from the paired phone. Accept it only if you trust the sender."
                         : "Show your code to the person sending the archive, then scan the code on their phone.")
                }
            } else {
                Button("Start receiving", systemImage: "qrcode", action: flow.start)
            }
            if let message = flow.message { Text(message) }
        }
        .modifier(PrivateTransferWake(active: flow.progress != nil))
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Receive an archive")
        .onChange(of: scenePhase) { if scenePhase == .background { flow.cancel() } }
        .onDisappear { flow.cancel() }
    }
}

@MainActor
private final class NearbyPrivateReceiveFlow: ObservableObject {
    @Published private(set) var session: NearbyPrivateReceiverSession?
    @Published private(set) var senderPinned = false
    @Published private(set) var offer: NearbyPrivateOffer?
    @Published private(set) var progress: Double?
    @Published private(set) var message: String?
    private var decision: CheckedContinuation<Bool, Never>?
    private let library = NearbyPrivateLibrary()

    func start() {
        guard session == nil else { return }
        message = nil
        do {
            session = try NearbyPrivateReceiverSession(directory: NearbyPrivateReceiverSession.appStagingDirectory, approve: { [weak self] offer in
                guard let self else { return false }
                return await self.approve(offer)
            }, install: { [library] offer, file in
                try await library.install(from: file, title: offer.title, digest: offer.sha256)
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
            message = "Waiting for the sender to offer an archive."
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
            message = "The archive is in Library."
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
