import CoreGraphics
import FoundationModels
import PhotosUI
import SwiftUI

struct OfflineChatView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var offlineModel = OfflineModelStore.shared
    @AppStorage(LibraryAnswer.preferDownloadedModelKey) private var preferDownloadedModel = false
    @State private var showingModel = false

    private var downloadedModel: URL? {
        guard DownloadedLanguageModel.isSupported, preferDownloadedModel || !LibraryAnswer.appleModelAvailable else { return nil }
        return offlineModel.installedURL
    }

    var body: some View {
        NavigationStack {
            Group {
                if let downloadedModel {
                    OfflineConversation(downloadedModel: downloadedModel).id(downloadedModel)
                } else if LibraryAnswer.appleModelAvailable {
                    OfflineConversation(downloadedModel: nil)
                } else {
                    ContentUnavailableView {
                        Label("On-device model unavailable", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text(DownloadedLanguageModel.isSupported
                            ? "Download an offline model to chat without internet."
                            : "Offline Chat needs an on-device model. You can still search saved references in Ask.")
                    } actions: {
                        if DownloadedLanguageModel.isSupported {
                            Button("Get offline model") { showingModel = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .navigationTitle("Offline Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showingModel) { OfflineModelSheet(store: offlineModel) }
        }
    }
}

struct OfflineModelSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: OfflineModelStore

    var body: some View {
        NavigationStack {
            OfflineModelDownloadView(store: store)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

private struct OfflineConversation: View {
    let downloadedModel: URL?
    @FocusState private var composing: Bool
    @State private var draft = ""
    @State private var messages: [Message] = []
    @State private var appleReply: AppleReply?
    @State private var response: Task<Void, Never>?
    @State private var status: String?
    @State private var confirmingReset = false
    @State private var contextFull = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoRequest: PhotoRequest?
    @State private var photo: OfflineChatPhoto?

    private static let maximumPromptLength = 1_500
    private static let instructions = "Be clear and concise. Say when you’re uncertain. Give general help and avoid inventing sources."
    private typealias AppleReply = @MainActor (String, CGImage?, (String) -> Void) async throws -> Void
    private var prompt: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var supportsPhotos: Bool {
        guard downloadedModel == nil else { return false }
        #if compiler(>=6.4)
        if #available(iOS 27, *) { return SystemLanguageModel.default.capabilities.contains(.vision) }
        #endif
        return false
    }

    private var canSend: Bool {
        response == nil && photoRequest == nil && (photo == nil || supportsPhotos) && !contextFull && !prompt.isEmpty &&
            prompt.count <= Self.maximumPromptLength
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if messages.isEmpty {
                        Text("Chat with the model on this phone. Use Ask to search and cite your saved references.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(message.isUser ? "You" : "Offline model").font(.subheadline.weight(.semibold))
                            if let photo = message.photo {
                                Image(photo, scale: 1, label: Text("Attached photo"))
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 200, alignment: .leading)
                            }
                            if message.text.isEmpty {
                                ProgressView("Preparing reply")
                            } else {
                                Text(message.text).textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    Color.clear.frame(height: 1).id("chat-end")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { scroll.scrollTo("chat-end", anchor: .bottom) }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New chat", systemImage: "plus.bubble") { confirmingReset = true }
                            .disabled(messages.isEmpty || response != nil || photoRequest != nil)
            }
        }
        .alert("Start a new chat?", isPresented: $confirmingReset) {
            Button("Start new chat", role: .destructive) { reset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current conversation will be cleared.")
        }
        .onChange(of: selectedPhoto) {
            guard let item = selectedPhoto else { return }
            selectedPhoto = nil
            photo = nil
            status = nil
            photoRequest = PhotoRequest(item: item)
        }
        .task(id: photoRequest?.id) {
            if let request = photoRequest { await loadPhoto(request) }
        }
        .onDisappear { response?.cancel() }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if prompt.count > Self.maximumPromptLength {
                Text("Shorten your message to 1,500 characters.").font(.footnote).foregroundStyle(.secondary)
            }
            if photoRequest != nil {
                HStack {
                    ProgressView("Preparing photo")
                    Spacer()
                    Button("Cancel photo", role: .cancel) { photoRequest = nil }
                        .buttonStyle(.plain)
                }
            } else if let photo {
                HStack(spacing: 8) {
                    Image(decorative: photo.preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 52, height: 52)
                        .accessibilityHidden(true)
                    Text("Photo attached")
                    Spacer()
                    Button("Remove photo", systemImage: "xmark.circle") { self.photo = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
            }
            HStack(alignment: .bottom) {
                if supportsPhotos {
                    PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current) {
                        Label(photo == nil ? "Attach photo" : "Replace photo", systemImage: "photo")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .disabled(response != nil || contextFull || photoRequest != nil)
                }
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .focused($composing)
                if let response {
                    Button("Stop", systemImage: "stop.circle") { response.cancel() }
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill") { send() }
                        .disabled(!canSend)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .background(.regularMaterial)
    }

    private func send() {
        guard canSend else { return }
        let text = prompt
        let photo = self.photo
        self.photo = nil
        draft = ""
        composing = false
        status = nil
        messages.append(Message(isUser: true, text: text, photo: photo?.preview))
        let reply = messages.count
        messages.append(Message(isUser: false, text: ""))
        response = Task { await respond(to: text, photo: photo?.image, at: reply) }
    }

    private func loadPhoto(_ request: PhotoRequest) async {
        defer { if photoRequest?.id == request.id { photoRequest = nil } }
        do {
            let attachment = try await request.item.loadTransferable(type: OfflineChatPhoto.self)
            try Task.checkCancellation()
            guard photoRequest?.id == request.id else { return }
            photo = attachment
            if attachment == nil { status = OfflineChatPhoto.ImportError.invalidPhoto.localizedDescription }
        } catch is CancellationError {
        } catch let error as OfflineChatPhoto.ImportError {
            if photoRequest?.id == request.id, !Task.isCancelled { status = error.localizedDescription }
        } catch {
            if photoRequest?.id == request.id, !Task.isCancelled {
                status = "This photo could not be loaded. Try a photo available on this phone."
            }
        }
    }

    private func respond(to prompt: String, photo: CGImage?, at reply: Int) async {
        defer {
            if messages[reply].text.isEmpty { messages.remove(at: reply) }
            response = nil
        }
        do {
            if let downloadedModel {
                let finishedTurns: [DownloadedLanguageModel.Turn] = messages[..<(reply - 1)].indices.dropFirst().compactMap { index in
                    let previous = messages[index - 1]
                    let current = messages[index]
                    guard previous.isUser, !current.isUser, current.isComplete else { return nil }
                    return DownloadedLanguageModel.Turn(question: previous.text, reply: current.text)
                }
                messages[reply].text = try await DownloadedLanguageModel.shared.generate(model: downloadedModel,
                    instructions: Self.instructions, prompt: prompt, history: finishedTurns,
                    maximumResponseTokens: 500, temperature: 0.6) { text in
                        messages[reply].text = text
                    }
            } else if #available(iOS 26, *) {
                let replyFromApple = appleReply ?? Self.makeAppleReply()
                appleReply = replyFromApple
                try await replyFromApple(prompt, photo) { messages[reply].text = $0 }
            }
            try Task.checkCancellation()
            if messages[reply].text.isEmpty { status = "The model returned an empty reply." }
            messages[reply].isComplete = !messages[reply].text.isEmpty
        } catch is CancellationError {
            status = "Reply stopped."
        } catch {
            if Task.isCancelled {
                status = "Reply stopped."
            } else if Self.contextExceeded(error) {
                contextFull = true
                status = "This conversation has reached the model’s limit. Start a new chat to continue."
            } else {
                status = "The on-device model couldn’t finish this reply. Try a shorter message or start a new chat."
            }
        }
    }

    @available(iOS 26, *)
    private static func responseStream(session: LanguageModelSession, to prompt: String, photo: CGImage?, options: GenerationOptions)
        -> LanguageModelSession.ResponseStream<String> {
        #if compiler(>=6.4)
        if #available(iOS 27, *), let photo {
            return session.streamResponse(options: options) {
                prompt
                Attachment(photo)
            }
        }
        #endif
        return session.streamResponse(to: prompt, options: options)
    }

    private func reset() {
        guard response == nil else { return }
        appleReply = nil
        messages.removeAll()
        draft = ""
        photo = nil
        selectedPhoto = nil
        photoRequest = nil
        status = nil
        contextFull = false
    }

    @available(iOS 26, *)
    private static func makeAppleReply() -> AppleReply {
        let session = LanguageModelSession(model: .default, instructions: instructions)
        return { prompt, photo, update in
            for try await part in responseStream(session: session, to: prompt, photo: photo,
                                                options: GenerationOptions(maximumResponseTokens: 500)) {
                try Task.checkCancellation()
                update(part.content)
            }
        }
    }

    private static func contextExceeded(_ error: Error) -> Bool {
        #if compiler(>=6.4)
        if #available(iOS 27, *), let error = error as? LanguageModelError,
           case .contextSizeExceeded = error { return true }
        #endif
        if #available(iOS 26, *), let error = error as? LanguageModelSession.GenerationError,
           case .exceededContextWindowSize = error { return true }
        return false
    }

    private struct Message: Identifiable {
        let id = UUID()
        let isUser: Bool
        var text: String
        var photo: CGImage? = nil
        var isComplete = false
    }

    private struct PhotoRequest {
        let id = UUID()
        let item: PhotosPickerItem
    }
}
