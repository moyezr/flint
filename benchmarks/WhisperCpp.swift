import AVFoundation
import Darwin

// Standalone runner linked to a local whisper.cpp build. No app dependency.
func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

func benchmark() throws {
    guard let path = ProcessInfo.processInfo.environment["FLINT_FIXTURES"],
          CommandLine.arguments.count == 2 else {
        print("Set FLINT_FIXTURES and pass the path to ggml-base.bin")
        exit(2)
    }
    let root = URL(fileURLWithPath: path)
    let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "wav" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    let start = now()
    guard let model = whisper_init_from_file_with_params(CommandLine.arguments[1], whisper_context_default_params()) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    defer { whisper_free(model) }
    print("FLINT_PREP \(now() - start)")
    var options = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
    options.print_progress = false
    options.print_realtime = false
    options.no_context = true

    func transcribe(_ url: URL) throws -> String {
        let file = try AVAudioFile(forReading: url)
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1,
              file.length > 0, file.length <= Int32.max,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0],
              whisper_full(model, options, channel, Int32(buffer.frameLength)) == 0
        else { throw CocoaError(.fileReadUnknown) }
        return (0..<whisper_full_n_segments(model)).map {
            String(cString: whisper_full_get_segment_text(model, $0))
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    _ = try transcribe(root.appendingPathComponent("short.wav"))
    for run in 1...3 {
        for file in files {
            let start = now()
            let text = try transcribe(file)
            let elapsed = now() - start
            var usage = rusage()
            guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw CocoaError(.fileReadUnknown) }
            let row: [String: Any] = [
                "id": file.deletingPathExtension().lastPathComponent,
                "run": run, "ms": elapsed, "text": text, "rss": usage.ru_maxrss
            ]
            let json = try JSONSerialization.data(withJSONObject: row)
            print("FLINT_RESULT \(String(decoding: json, as: UTF8.self))")
        }
    }
}
try benchmark()
