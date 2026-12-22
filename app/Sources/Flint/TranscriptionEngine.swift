import FluidAudio
import Foundation
import WhisperKit

struct TranscriptionEngine {
    static let noUsableAudioMessage = "No usable audio was captured."
    static let noSpeechDetectedMessage = "No speech detected."
    static let localTranscriptionFailedMessage = "Local transcription failed."

    private let modelManager: ModelManager

    init(modelManager: ModelManager = ModelManager()) {
        self.modelManager = modelManager
    }

    enum TranscriptionError: LocalizedError {
        case audioFileMissing(URL)
        case audioFileEmpty(URL)
        case digitalSilence
        case emptyTranscript

        var errorDescription: String? {
            switch self {
            case .audioFileMissing(let url):
                return "Audio file does not exist: \(url.path)"
            case .audioFileEmpty(let url):
                return "Audio file is empty: \(url.path)"
            case .digitalSilence:
                return "All decoded audio samples were zero."
            case .emptyTranscript:
                return "The local model returned an empty transcript."
            }
        }
    }

    static func userFacingMessage(for error: Error) -> String {
        switch error {
        case TranscriptionError.audioFileMissing, TranscriptionError.audioFileEmpty:
            return noUsableAudioMessage
        case TranscriptionError.digitalSilence, TranscriptionError.emptyTranscript:
            return noSpeechDetectedMessage
        default:
            return localTranscriptionFailedMessage
        }
    }

    func transcribe(audioFileURL: URL, tier: ModelTier? = nil) async throws -> String {
        let samples = try Self.loadSamples(from: audioFileURL)
        let descriptor = modelManager.configurationDescriptor(for: tier ?? modelManager.selectedTier())
        let pipeline = try await TranscriptionPipeline.shared.model(for: descriptor)
        return try await pipeline.transcribe(samples: samples)
    }

    static func loadSamples(from audioFileURL: URL) throws -> [Float] {
        guard FileManager.default.fileExists(atPath: audioFileURL.path) else {
            throw TranscriptionError.audioFileMissing(audioFileURL)
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: audioFileURL.path)
        if (attributes[.size] as? NSNumber)?.int64Value == 0 {
            throw TranscriptionError.audioFileEmpty(audioFileURL)
        }

        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioFileURL.path)
        guard !samples.isEmpty else { throw TranscriptionError.audioFileEmpty(audioFileURL) }
        guard hasSignal(samples) else { throw TranscriptionError.digitalSilence }
        return samples
    }

    // Whisper can invent words on digital silence. Preserve even a single quiet or late sample.
    static func hasSignal(_ samples: [Float]) -> Bool {
        samples.contains { $0 != 0 }
    }

    func prepareSelectedModel() async throws {
        try await prepareModel(for: modelManager.selectedTier())
    }

    func prepareModel(for tier: ModelTier) async throws {
        let descriptor = modelManager.configurationDescriptor(for: tier)
        _ = try await TranscriptionPipeline.shared.model(for: descriptor)
    }

    static func whisperKitConfigDescriptor(for descriptor: ModelConfigurationDescriptor) -> WhisperKitConfigDescriptor {
        if let modelFolder = descriptor.modelFolder {
            return WhisperKitConfigDescriptor(
                model: nil,
                downloadBase: descriptor.downloadBase,
                modelFolder: modelFolder.path
            )
        }

        return WhisperKitConfigDescriptor(
            model: descriptor.modelName,
            downloadBase: descriptor.downloadBase,
            modelFolder: nil
        )
    }
}

struct WhisperKitConfigDescriptor: Equatable {
    let model: String?
    let downloadBase: URL?
    let modelFolder: String?
}

actor TranscriptionModel {
    private enum Backend {
        case whisper(WhisperKit)
        case parakeet(AsrManager)
    }

    private let backend: Backend

    init(config: WhisperKitConfig) async throws {
        backend = .whisper(try await WhisperKit(config))
    }

    init(parakeetFolder: URL) async throws {
        // Validate partial bundles once at load time, before Core ML opens their weights.
        guard parakeetFolder.lastPathComponent == ModelTier.parakeet.modelName,
              AsrModels.modelsExist(at: parakeetFolder, version: .v3, encoderPrecision: .int8V2) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // loadLocal never resolves a repository or attempts to repair missing files online.
        let models = try AsrModels.loadLocal(from: parakeetFolder, version: .v3, encoderPrecision: .int8V2)
        try Task.checkCancellation()
        let manager = AsrManager()
        try await manager.loadModels(models)
        backend = .parakeet(manager)
    }

    // Preserve short words by padding only clips below FluidAudio's input minimum.
    static func parakeetInput(_ samples: [Float]) -> [Float] {
        let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: ASRConstants.sampleRate)
        guard samples.count < minimum else { return samples }
        return samples + Array(repeating: 0, count: minimum - samples.count)
    }

    func transcribe(samples: [Float]) async throws -> String {
        let text: String
        switch backend {
        case .whisper(let whisperKit):
            let results = try await whisperKit.transcribe(audioArray: samples)
            text = results.map(\.text).joined(separator: " ")
        case .parakeet(let manager):
            // Share the loaded models, never a decoder state across dictations.
            var state = try TdtDecoderState()
            text = try await manager.transcribe(Self.parakeetInput(samples), decoderState: &state).text
        }
        let transcript = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            throw TranscriptionEngine.TranscriptionError.emptyTranscript
        }

        return transcript
    }
}

actor TranscriptionPipeline {
    static let shared = TranscriptionPipeline()

    // A completed task retains its result. Replacing this single slot releases the
    // previous model as soon as any ongoing transcription finishes with it.
    private var current: (descriptor: ModelConfigurationDescriptor, task: Task<TranscriptionModel, Error>)?
    private let load: @Sendable (ModelConfigurationDescriptor) async throws -> TranscriptionModel

    init(load: @escaping @Sendable (ModelConfigurationDescriptor) async throws -> TranscriptionModel = { descriptor in
        if descriptor.tier == .parakeet {
            guard let folder = descriptor.modelFolder else { throw CocoaError(.fileNoSuchFile) }
            return try await TranscriptionModel(parakeetFolder: folder)
        }
        let config = TranscriptionEngine.whisperKitConfigDescriptor(for: descriptor)
        return try await TranscriptionModel(config: WhisperKitConfig(
            model: config.model,
            downloadBase: config.downloadBase,
            modelFolder: config.modelFolder
        ))
    }) {
        self.load = load
    }

    func model(for descriptor: ModelConfigurationDescriptor) async throws -> TranscriptionModel {
        try Task.checkCancellation()
        if let current, current.descriptor == descriptor, !current.task.isCancelled {
            let model = try await current.task.value
            try Task.checkCancellation()
            return model
        }

        let task = Task { [load] in try await load(descriptor) }
        current = (descriptor, task)
        do {
            let model = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                // A timed-out preparation must be replaceable even if Core ML is still loading.
                task.cancel()
            }
            try Task.checkCancellation()
            return model
        } catch {
            if current?.task == task { current = nil }
            throw error
        }
    }
}
