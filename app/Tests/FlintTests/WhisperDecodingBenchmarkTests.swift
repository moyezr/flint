import AVFoundation
import Darwin
import WhisperKit
import XCTest
@testable import Flint

final class WhisperDecodingBenchmarkTests: XCTestCase {
    func testLocalDecoding() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["FLINT_FIXTURES"] else {
            throw XCTSkip("Set FLINT_FIXTURES to the synthetic WAV directory for the engine comparison.")
        }

        let tier = try XCTUnwrap(environment["FLINT_TIER"].flatMap(ModelTier.init(rawValue:)))
        guard tier == .accurate || tier == .balanced else { return XCTFail("Expected accurate or balanced") }
        let options: DecodingOptions?
        switch environment["FLINT_VARIANT"] {
        case "default": options = nil
        case "optimized": options = DecodingOptions(withoutTimestamps: true)
        default: return XCTFail("Expected default or optimized")
        }

        let fixtures = URL(fileURLWithPath: path, isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let warmup = try XCTUnwrap(files.first { $0.lastPathComponent == "short.wav" })
        for file in files {
            let audio = try AVAudioFile(forReading: file)
            guard audio.length > 0, audio.fileFormat.sampleRate == 16_000, audio.fileFormat.channelCount == 1 else {
                return XCTFail("Expected nonempty 16 kHz mono WAV: \(file.lastPathComponent)")
            }
        }

        let root = URL(fileURLWithPath: try XCTUnwrap(environment["FLINT_MODELS"]), isDirectory: true)
        let models = root.appendingPathComponent("models")
        let folder = models.appendingPathComponent("argmaxinc/whisperkit-coreml/openai_whisper-\(tier.modelName)")
        let tokenizerName = tier == .accurate ? "large-v3" : tier.modelName
        let tokenizer = models.appendingPathComponent("openai/whisper-\(tokenizerName)")
        // WhisperKit can retry a corrupt tokenizer from the Hub even with model downloads disabled.
        _ = try await AutoTokenizerWrapper.from(modelFolder: tokenizer)

        let start = ProcessInfo.processInfo.systemUptime
        let pipeline = try await WhisperKit(WhisperKitConfig(
            modelFolder: folder.path, tokenizerFolder: tokenizer, verbose: false, load: true, download: false
        ))
        print("FLINT_PREP \((ProcessInfo.processInfo.systemUptime - start) * 1000)")
        _ = try await pipeline.transcribe(audioPath: warmup.path, decodeOptions: options)

        for run in 1...3 {
            for file in files {
                let start = ProcessInfo.processInfo.systemUptime
                let results = try await pipeline.transcribe(audioPath: file.path, decodeOptions: options)
                let text = results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
                var usage = rusage()
                guard getrusage(RUSAGE_SELF, &usage) == 0 else { return XCTFail("Unable to read peak RSS") }
                let row: [String: Any] = [
                    "id": file.deletingPathExtension().lastPathComponent,
                    "run": run, "ms": elapsed, "text": text, "rss": usage.ru_maxrss
                ]
                let json = try JSONSerialization.data(withJSONObject: row)
                print("FLINT_RESULT \(String(decoding: json, as: UTF8.self))")
            }
        }
    }
}
