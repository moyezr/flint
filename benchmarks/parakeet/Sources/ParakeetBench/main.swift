import Darwin
import FluidAudio
import Foundation

struct Measurement: Encodable {
    let id: String
    let run: Int
    let ms: Double
    let text: String
    let rss: Int
}

func peakMemory() throws -> Int {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw POSIXError(.EIO) }
    return usage.ru_maxrss
}

func milliseconds(since start: ContinuousClock.Instant) -> Double {
    let components = start.duration(to: .now).components
    return Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
}

ModelRegistry.revisionOverrides = [
    "FluidInference/parakeet-tdt-0.6b-v3-coreml": "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"
]
let directory = URL(fileURLWithPath: ".build/parakeet-tdt-0.6b-v3", isDirectory: true)
if CommandLine.arguments.dropFirst() == ["--prepare"] {
    _ = try await AsrModels.download(to: directory, version: .v3, encoderPrecision: .int8V2)
    exit(0)
}

ModelHub.offlineMode = true
guard let path = ProcessInfo.processInfo.environment["FLINT_FIXTURES"], path.hasPrefix("/") else {
    print("Set FLINT_FIXTURES to the absolute synthetic fixture directory.")
    exit(2)
}
let root = URL(fileURLWithPath: path, isDirectory: true)
let clips = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "wav" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }

guard let short = clips.first(where: { $0.lastPathComponent == "short.wav" }),
      AsrModels.modelsExist(at: directory, version: .v3, encoderPrecision: .int8V2) else {
    print("Missing short.wav or local models. Run --prepare first.")
    exit(2)
}

let start = ContinuousClock.now
let models = try await AsrModels.load(from: directory, version: .v3, encoderPrecision: .int8V2)
let engine = AsrManager()
try await engine.loadModels(models)
print("FLINT_PREP \(milliseconds(since: start))")

// Start each utterance with fresh decoder state, including the discarded warmup.
func transcribe(_ clip: URL) async throws -> String {
    var state = try TdtDecoderState()
    return try await engine.transcribe(clip, decoderState: &state).text
}

_ = try await transcribe(short)
let encoder = JSONEncoder()
for run in 1...3 {
    for clip in clips {
        let begin = ContinuousClock.now
        let text = try await transcribe(clip)
        let elapsed = milliseconds(since: begin)
        let measurement = Measurement(
            id: clip.deletingPathExtension().lastPathComponent, run: run,
            ms: elapsed, text: text, rss: try peakMemory()
        )
        print("FLINT_RESULT " + String(decoding: try encoder.encode(measurement), as: UTF8.self))
    }
}
