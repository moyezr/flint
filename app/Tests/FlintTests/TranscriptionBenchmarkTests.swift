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
        let manager = ModelManager(defaults: defaults)
        let models = manager.modelCacheRoot.appendingPathComponent("models")
        let folder = models.appendingPathComponent("argmaxinc/whisperkit-coreml/openai_whisper-\(tier.modelName)")
        let tokenizer = tier == .accurate ? "large-v3" : tier.modelName
        let tokenizerFolder = models.appendingPathComponent("openai/whisper-\(tokenizer)")
        for url in [folder.appendingPathComponent("AudioEncoder.mlmodelc"),
                    folder.appendingPathComponent("MelSpectrogram.mlmodelc"),
                    folder.appendingPathComponent("TextDecoder.mlmodelc"),
                    tokenizerFolder.appendingPathComponent("tokenizer.json"),
                    tokenizerFolder.appendingPathComponent("tokenizer_config.json")] {
            guard FileManager.default.fileExists(atPath: url.path) else {
                return XCTFail("Prepare \(tier.displayName) in Flint first. Missing \(url.lastPathComponent).")
            }
        }
        defaults.set(folder.path, forKey: "installedModelFolder.\(tier.rawValue)")
        manager.saveSelectedTier(tier)
        _ = try XCTUnwrap(manager.selectedConfigurationDescriptor().modelFolder)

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
    }

    private func words(_ text: String) -> [Substring] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }
    }
}
