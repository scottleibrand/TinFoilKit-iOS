import AVFoundation
import Speech
import SwiftUI

@MainActor
final class AskDictation: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isListening = false
    @Published private(set) var message: String?

    private var attempt: UUID?
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var previousAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var finishTimeout: Task<Void, Never>?

    func start(locale: Locale, onText: @escaping (String) -> Void) {
        guard !isActive else { return }
        message = nil
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            message = "Offline dictation is unavailable for this language."
            return
        }

        let id = UUID()
        attempt = id
        isActive = true
        Task {
            let speechAllowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
            guard attempt == id else { return }
            guard speechAllowed else {
                cancel()
                message = "Allow Speech Recognition in Settings to dictate a question."
                return
            }
            let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
            guard attempt == id else { return }
            guard microphoneAllowed else {
                cancel()
                message = "Allow Microphone access in Settings to dictate a question."
                return
            }
            do {
                try beginCapture(recognizer, id: id, onText: onText)
            } catch {
                cancel()
                message = "Couldn’t start offline dictation. You can type your question."
            }
        }
    }

    func finish() {
        guard isListening, let id = attempt else {
            cancel()
            return
        }
        stopAudio()
        request?.endAudio()
        recognition?.finish()
        finishTimeout = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, attempt == id else { return }
            cancel()
        }
    }

    func cancel() {
        attempt = nil
        finishTimeout?.cancel()
        finishTimeout = nil
        stopAudio()
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
        recognizer = nil
        isActive = false
    }

    private func beginCapture(_ recognizer: SFSpeechRecognizer, id: UUID, onText: @escaping (String) -> Void) throws {
        guard recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw CocoaError(.featureUnsupported)
        }
        let engine = AVAudioEngine()
        let audio = AVAudioSession.sharedInstance()
        let previous = (audio.category, audio.mode, audio.categoryOptions)
        try audio.setCategory(.record, mode: .measurement)
        previousAudio = previous
        try audio.setActive(true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CocoaError(.featureUnsupported)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.request = request
        self.recognizer = recognizer
        self.engine = engine
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, attempt == id else { return }
                if let text, !text.isEmpty { onText(text) }
                if final || failed {
                    let wasListening = isListening
                    cancel()
                    if failed, wasListening {
                        message = "Offline dictation stopped. You can edit or type your question."
                    }
                }
            }
        }
        engine.prepare()
        try engine.start()
        isListening = true
    }

    private func stopAudio() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }
        if let (category, mode, options) = previousAudio {
            let audio = AVAudioSession.sharedInstance()
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            try? audio.setCategory(category, mode: mode, options: options)
            previousAudio = nil
        }
        isListening = false
    }
}
