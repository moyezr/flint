import AVFoundation
import XCTest
@testable import Flint

final class TranscriptionEngineTests: XCTestCase {
    func testMissingAudioFileThrowsBeforeTranscription() async {
        let engine = TranscriptionEngine()
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("flint-missing-\(UUID().uuidString)")
            .appendingPathExtension("m4a")

        await XCTAssertThrowsErrorAsync(try await engine.transcribe(audioFileURL: missingURL)) { error in
            guard case TranscriptionEngine.TranscriptionError.audioFileMissing(missingURL) = error else {
                return XCTFail("Expected audioFileMissing, got \(error)")
            }
        }
    }

    func testEmptyAudioFileThrowsBeforeTranscription() async throws {
        let engine = TranscriptionEngine()
        let emptyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("flint-empty-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        FileManager.default.createFile(atPath: emptyURL.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: emptyURL) }

        await XCTAssertThrowsErrorAsync(try await engine.transcribe(audioFileURL: emptyURL)) { error in
            guard case TranscriptionEngine.TranscriptionError.audioFileEmpty(emptyURL) = error else {
                return XCTFail("Expected audioFileEmpty, got \(error)")
            }
        }
    }

    func testDigitalSilenceIsRejectedBeforeModelLookup() throws {
        for ext in ["wav", "m4a"] {
            let url = try makeAudioFile(extension: ext)
            defer { try? FileManager.default.removeItem(at: url) }

            XCTAssertThrowsError(try TranscriptionEngine.loadSamples(from: url)) { error in
                guard case TranscriptionEngine.TranscriptionError.digitalSilence = error else {
                    return XCTFail("Expected digital silence for \(ext), got \(error)")
                }
                XCTAssertEqual(TranscriptionEngine.userFacingMessage(for: error), "No speech detected.")
            }
        }
    }

    func testQuietLastSampleIsPreserved() {
        var samples = [Float](repeating: 0, count: 16_000)
        samples[15_999] = -0.000001
        XCTAssertTrue(TranscriptionEngine.hasSignal(samples))
    }

    func testQuietLatePCM16SamplesSurviveDecoding() throws {
        let amplitude: Float = 4.0 / 32_768
        let url = try makeAudioFile(extension: "wav", tail: amplitude)
        defer { try? FileManager.default.removeItem(at: url) }

        let samples = try TranscriptionEngine.loadSamples(from: url)
        XCTAssertEqual(samples.suffix(128).first, amplitude)
    }

    private func makeAudioFile(extension ext: String, tail: Float = 0) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
        let rate = ext == "wav" ? 16_000.0 : 44_100.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let settings: [String: Any] = ext == "wav" ? [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false
        ] : [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
        buffer.frameLength = buffer.frameCapacity
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        channel.update(repeating: 0, count: Int(buffer.frameLength))
        channel.advanced(by: Int(buffer.frameLength) - 128).update(repeating: tail, count: 128)
        try file.write(from: buffer)
        return url
    }

    func testUserFacingMessageMapsMissingAndEmptyAudioToNoUsableAudio() {
        let missingError = TranscriptionEngine.TranscriptionError.audioFileMissing(URL(fileURLWithPath: "/tmp/missing.m4a"))
        let emptyError = TranscriptionEngine.TranscriptionError.audioFileEmpty(URL(fileURLWithPath: "/tmp/empty.m4a"))

        XCTAssertEqual(TranscriptionEngine.userFacingMessage(for: missingError), "No usable audio was captured.")
        XCTAssertEqual(TranscriptionEngine.userFacingMessage(for: emptyError), "No usable audio was captured.")
    }

    func testUserFacingMessageMapsEmptyTranscriptToNoSpeechDetected() {
        XCTAssertEqual(
            TranscriptionEngine.userFacingMessage(for: TranscriptionEngine.TranscriptionError.emptyTranscript),
            "No speech detected."
        )
    }

    func testUserFacingMessageMapsGenericTranscriptionFailure() {
        XCTAssertEqual(
            TranscriptionEngine.userFacingMessage(for: NSError(domain: "WhisperKit", code: 1)),
            "Local transcription failed."
        )
    }

    func testDictationOutputPolicyRejectsEmptyOutput() {
        XCTAssertNil(DictationOutputPolicy.usableOutput(from: " \n\t "))
        XCTAssertEqual(DictationOutputPolicy.emptyOutputMessage, "No speech detected.")
    }

    func testDictationOutputPolicyTrimsUsableOutput() {
        XCTAssertEqual(DictationOutputPolicy.usableOutput(from: "  hello world\n"), "hello world")
    }
}

private func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    _ errorHandler: (Error) -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("Expected error to be thrown.", file: file, line: line)
    } catch {
        errorHandler(error)
    }
}
