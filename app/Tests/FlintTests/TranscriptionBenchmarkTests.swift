import AVFoundation
import XCTest
@testable import Flint

final class TranscriptionBenchmarkTests: XCTestCase {
    func testLocalTranscription() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["FLINT_BENCHMARK_AUDIO"] else {
            throw XCTSkip("Run Scripts/benchmark-transcription.sh with a locally prepared model.")
        }
        let reference = try XCTUnwrap(environment["FLINT_BENCHMARK_REFERENCE"])
        let tier = try XCTUnwrap(environment["FLINT_BENCHMARK_TIER"].flatMap(ModelTier.init(rawValue:)))
        let audio = URL(fileURLWithPath: path)
        let file = try AVAudioFile(forReading: audio)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        XCTAssertGreaterThan(seconds, 0)

        let suite = "FlintBenchmark.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = environment["FLINT_BENCHMARK_MODELS"].map { URL(fileURLWithPath: $0) }
            ?? ModelManager.defaultModelCacheRoot()
        let manager = ModelManager(defaults: defaults, modelCacheRoot: root)
        try selectInstalled(tier, manager: manager, defaults: defaults)

        let engine = TranscriptionEngine(modelManager: manager)
        let clock = ContinuousClock()
        let dictionary = DictionaryEngine(userDefaults: defaults)
        let sentence = "Call the api with json from post gress using type script and next js from git hub. "
        for count in [1, 100] {
            let input = String(repeating: sentence, count: count)
            let expected = String(repeating: "Call the API with JSON from Postgres using TypeScript and Next.js from GitHub. ", count: count)
            var times: [Duration] = []
            for _ in 0..<101 {
                let start = clock.now
                let result = dictionary.apply(to: input, snapshot: .empty, activeApp: nil, language: "auto")
                times.append(start.duration(to: clock.now))
                XCTAssertEqual(result.text, expected)
            }
            print("Flint benchmark dictionary_sentences=\(count) median=\(times.sorted()[times.count / 2])")
        }

        let preparation = try await clock.measure { try await engine.prepareSelectedModel() }
        print("Flint benchmark model=\(tier.modelName) audio_s=\(seconds) preparation=\(preparation)")

        var warm: [Duration] = []
        var matches = 0
        for run in 0...9 {
            let start = clock.now
            let transcript = try await engine.transcribe(audioFileURL: audio)
            let elapsed = start.duration(to: clock.now)
            if run > 0 { warm.append(elapsed) }
            let match = words(transcript) == words(reference)
            if match { matches += 1 }
            print("Flint benchmark run=\(run) elapsed=\(elapsed) match=\(match)")
        }
        warm.sort()
        print("Flint benchmark warm_median=\(warm[warm.count / 2]) warm_max=\(warm[warm.count - 1]) matches=\(matches)/10")

        // Exercise eviction and fresh decoder state separately from timed samples.
        if tier == .parakeet, environment["FLINT_VERIFY_SWITCH"] == "1" {
            for next in [ModelTier.accurate, .parakeet] {
                try selectInstalled(next, manager: manager, defaults: defaults)
                try await engine.prepareSelectedModel()
                let transcript = try await engine.transcribe(audioFileURL: audio)
                XCTAssertEqual(words(transcript), words(reference))
                print("Verified switch to \(next.modelName)")
            }
        }
    }

    private func selectInstalled(_ tier: ModelTier, manager: ModelManager, defaults: UserDefaults) throws {
        let folder: URL
        if tier == .parakeet {
            folder = manager.modelCacheRoot.appendingPathComponent(tier.modelName)
        } else {
            let models = manager.modelCacheRoot.appendingPathComponent("models")
            folder = models.appendingPathComponent("argmaxinc/whisperkit-coreml/openai_whisper-\(tier.modelName)")
            let tokenizer = tier == .accurate ? "large-v3" : tier.modelName
            let tokenizerFolder = models.appendingPathComponent("openai/whisper-\(tokenizer)")
            for url in [folder.appendingPathComponent("AudioEncoder.mlmodelc"),
                        folder.appendingPathComponent("MelSpectrogram.mlmodelc"),
                        folder.appendingPathComponent("TextDecoder.mlmodelc"),
                        tokenizerFolder.appendingPathComponent("tokenizer.json"),
                        tokenizerFolder.appendingPathComponent("tokenizer_config.json")] {
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
                }
            }
        }
        defaults.set(folder.path, forKey: "installedModelFolder.\(tier.rawValue)")
        manager.saveSelectedTier(tier)
        _ = try XCTUnwrap(manager.selectedConfigurationDescriptor().modelFolder,
                          "Prepare \(tier.displayName) first.")
    }

    private func words(_ text: String) -> [Substring] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }
    }
}
