import XCTest
import AVFoundation
@testable import Flint

final class AudioRecorderTests: XCTestCase {
    func testUnavailableSelectionNeverStartsTheDefaultMicrophone() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try MicrophoneRecording(
            deviceID: "missing-\(UUID())", url: url, settings: AudioRecorder.recordingSettings
        )) { error in
            XCTAssertEqual(error as? AudioRecorder.RecorderError, .microphoneUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSelectedInputWritesReadableMonoAACWithSyntheticSamples() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try MicrophoneFileWriter(url: url, settings: AudioRecorder.recordingSettings)
        let frames = Int(writer.samples.frameCapacity)
        let tone = (0..<frames).map { Float(sin(Double($0) * 0.2)) * 0.2 }
        for _ in 0..<25 {
            XCTAssertTrue(tone.withUnsafeBytes { writer.append($0.baseAddress!, byteCount: $0.count) })
        }
        writer.finish()
        XCTAssertFalse(writer.failed)
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(audio.processingFormat.sampleRate, 44_100)
        XCTAssertEqual(audio.processingFormat.channelCount, 1)
        XCTAssertEqual(Double(audio.length) / 44_100, 0.5, accuracy: 0.06)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 8192))
        try audio.read(into: buffer)
        let values = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        XCTAssertTrue(values.contains { abs($0) > 0.05 })
    }

    func testDecibelNormalizationClampsQuietValuesToZero() {
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: -160), 0)
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: -60), 0)
    }

    func testDecibelNormalizationMapsConfiguredRange() {
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: -30), 0.5, accuracy: 0.001)
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: 0), 1)
    }

    func testDecibelNormalizationClampsLoudValuesToOne() {
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: 6), 1)
    }

    func testDecibelNormalizationHandlesInvalidValues() {
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: .nan), 0)
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: -.infinity), 0)
        XCTAssertEqual(AudioLevelNormalizer.normalizedLevel(fromDecibels: .infinity), 1)
    }
}
