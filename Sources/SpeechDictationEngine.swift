import Foundation
import AVFoundation
import Speech

enum DictationError: LocalizedError {
    case recognizerUnavailable
    case audioInputUnavailable
    case onDeviceUnsupported

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable:
            return "Speech recognizer is unavailable for the selected language."
        case .audioInputUnavailable:
            return "No active microphone input was found."
        case .onDeviceUnsupported:
            return "On-device recognition isn't supported for this language. Turn off 'On-Device Only' in Settings."
        }
    }
}

@MainActor
final class SpeechDictationEngine {
    var onPartialText: ((String) -> Void)?
    var onAudioLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private var latestNonEmptyText: String = ""
    private var isStopping: Bool = false
    private var hasDeliveredFinal: Bool = false
    private var finalCompletion: ((Result<String, Error>) -> Void)?
    private var finalizeTimeoutWorkItem: DispatchWorkItem?
    private var tailGraceWorkItem: DispatchWorkItem?

    var isRunning: Bool {
        audioEngine != nil || recognitionTask != nil
    }

    func start(
        localeIdentifier: String,
        onDeviceOnly: Bool,
        autoPunctuation: Bool
    ) throws {
        cancel()

        let locale = Locale(identifier: localeIdentifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw DictationError.recognizerUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = autoPunctuation
        // "On-device only" is honoured when this language supports it; otherwise we fall back to
        // Apple's normal recognition instead of failing and returning nothing.
        let useOnDevice = onDeviceOnly && recognizer.supportsOnDeviceRecognition
        request.requiresOnDeviceRecognition = useOnDevice
        AppLog.log("speech: start locale=\(localeIdentifier) onDevice=\(useOnDevice) (requested=\(onDeviceOnly), supported=\(recognizer.supportsOnDeviceRecognition))")

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            throw DictationError.audioInputUnavailable
        }

        latestNonEmptyText = ""
        isStopping = false
        hasDeliveredFinal = false
        finalCompletion = nil
        speechRecognizer = recognizer
        recognitionRequest = request
        audioEngine = engine

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.computeNormalizedRMS(buffer: buffer)
            DispatchQueue.main.async {
                self?.onAudioLevel?(level)
            }
        }

        engine.prepare()
        try engine.start()

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }

                if let result = result {
                    let transcript = result.bestTranscription.formattedString
                    if !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.latestNonEmptyText = transcript
                        self.onPartialText?(transcript)
                    }

                    if result.isFinal {
                        let finalString = transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? self.latestNonEmptyText
                            : transcript
                        self.completeFinalization(with: .success(finalString))
                        return
                    }
                }

                if let error = error {
                    let nsErr = error as NSError
                    AppLog.log("speech: error \(nsErr.domain) \(nsErr.code) \(nsErr.localizedDescription) | stopping=\(self.isStopping) heard=\"\(self.latestNonEmptyText)\"")
                    // If we already captured spoken words, prefer returning them on stop rather than failing.
                    if self.isStopping {
                        self.completeFinalization(with: .success(self.latestNonEmptyText))
                    } else if self.latestNonEmptyText.isEmpty {
                        let nsError = error as NSError
                        // Ignore benign "no speech detected" / cancellation codes if stopping
                        if nsError.code != 216 && nsError.code != 301 {
                            self.onError?(error.localizedDescription)
                        }
                    }
                }
            }
        }
    }

    func stopAndFinalize(completion: @escaping (Result<String, Error>) -> Void) {
        guard !isStopping else { return }
        isStopping = true
        finalCompletion = completion

        // Brief 140ms tail window so trailing syllables aren't clipped when releasing the key.
        let tailWork = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stopAudioCapture()
                self.recognitionRequest?.endAudio()

                // Safety timeout in case SFSpeechRecognizer never sends isFinal (e.g. silence).
                let timeoutWork = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.completeFinalization(with: .success(self.latestNonEmptyText))
                    }
                }
                self.finalizeTimeoutWorkItem = timeoutWork
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: timeoutWork)
            }
        }
        tailGraceWorkItem = tailWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: tailWork)
    }

    func cancel() {
        tailGraceWorkItem?.cancel()
        tailGraceWorkItem = nil
        finalizeTimeoutWorkItem?.cancel()
        finalizeTimeoutWorkItem = nil

        stopAudioCapture()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()

        recognitionTask = nil
        recognitionRequest = nil
        speechRecognizer = nil
        finalCompletion = nil
        latestNonEmptyText = ""
        isStopping = false
        hasDeliveredFinal = false
    }

    private func stopAudioCapture() {
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
    }

    private func completeFinalization(with result: Result<String, Error>) {
        guard !hasDeliveredFinal else { return }
        hasDeliveredFinal = true

        tailGraceWorkItem?.cancel()
        tailGraceWorkItem = nil
        finalizeTimeoutWorkItem?.cancel()
        finalizeTimeoutWorkItem = nil

        stopAudioCapture()
        recognitionTask?.finish()
        recognitionTask = nil
        recognitionRequest = nil
        speechRecognizer = nil

        let callback = finalCompletion
        finalCompletion = nil
        isStopping = false

        if case .success(let text) = result {
            AppLog.log("speech: final text (\(text.count) chars)")
        }
        callback?(result)
    }

    private nonisolated static func computeNormalizedRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        let samples = channelData[0]
        var sumSquares: Float = 0
        for i in 0..<frameLength {
            let s = samples[i]
            sumSquares += s * s
        }
        let rms = sqrt(sumSquares / Float(frameLength))
        // Convert to perceptual 0...1 range
        let db = 20 * log10(max(rms, 0.00001))
        let normalized = max(0, min(1, (db + 52) / 42))
        return normalized
    }
}
