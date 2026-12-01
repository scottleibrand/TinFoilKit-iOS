import Foundation
#if canImport(LiteRTLM)
import LiteRTLM
#endif

actor DownloadedLanguageModel {
    static let shared = DownloadedLanguageModel()

    static var isSupported: Bool {
        #if canImport(LiteRTLM)
        return ProcessInfo.processInfo.physicalMemory >= 5 * 1_024 * 1_024 * 1_024
        #else
        return false
        #endif
    }

    struct Turn: Sendable {
        let question: String
        let reply: String
    }

    private var generating = false

    func generate(
        model: URL,
        instructions: String,
        prompt: String,
        history: [Turn] = [],
        maximumResponseTokens: Int,
        temperature: Float,
        onUpdate: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) async throws -> String {
        #if canImport(LiteRTLM)
        try Task.checkCancellation()
        guard Self.isSupported else { throw GenerationFailure.unavailable }
        guard !generating else { throw GenerationFailure.busy }
        generating = true
        defer { generating = false }

        let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
            .appendingPathComponent("OfflineLanguageModel", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let configuration = try EngineConfig(modelPath: model.path, backend: .cpu(),
                                             maxNumTokens: 4_096, cacheDir: cache.path)
        let engine = Engine(engineConfig: configuration)
        try await engine.initialize()
        try Task.checkCancellation()
        let sampler = try SamplerConfig(topK: 32, topP: 0.9, temperature: temperature)
        let messages = history.suffix(3).flatMap { turn in
            [LiteRTLM.Message(String(turn.question.prefix(650))),
             LiteRTLM.Message(String(turn.reply.prefix(650)), role: .model)]
        }
        let conversation = try await engine.createConversation(with: ConversationConfig(
            systemMessage: LiteRTLM.Message(instructions, role: .system), initialMessages: messages,
            samplerConfig: sampler, thinkingConfig: ThinkingConfig(enableThinking: false)
        ))

        try Task.checkCancellation()
        let stream = conversation.sendMessageStream(LiteRTLM.Message(prompt), maxOutputTokens: maximumResponseTokens)
        let worker = Task.detached(priority: .userInitiated) {
            var reply = ""
            for try await chunk in stream {
                let text = chunk.toString
                guard !text.isEmpty else { continue }
                reply += text
                await onUpdate(reply)
            }
            return reply
        }
        let reply = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            try? conversation.cancel()
        }
        try Task.checkCancellation()
        return reply
        #else
        throw GenerationFailure.unavailable
        #endif
    }

    enum GenerationFailure: LocalizedError {
        case unavailable, busy

        var errorDescription: String? {
            switch self {
            case .unavailable: return "The downloaded model is unavailable on this device."
            case .busy: return "The downloaded model is finishing another reply. Try again in a moment."
            }
        }
    }
}
