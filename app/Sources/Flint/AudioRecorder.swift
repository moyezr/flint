import AVFoundation
import Foundation

struct AudioPowerLevels: Equatable {
    let average: Float
    let peak: Float

    static let zero = AudioPowerLevels(average: 0, peak: 0)
}

final class AudioRecorder: NSObject, AVAudioRecorderDelegate {
    enum RecorderError: LocalizedError {
        case microphonePermissionDenied
        case microphoneUnavailable
        case recordingFailed
        case recorderDidNotStart
        case notRecording

        var errorDescription: String? {
            switch self {
            case .microphonePermissionDenied:
                return "Microphone permission is required."
            case .microphoneUnavailable:
                return "Reconnect mic or change it in Settings."
            case .recordingFailed:
                return "Microphone recording failed."
            case .recorderDidNotStart:
                return "The audio recorder did not start."
            case .notRecording:
                return "No active recording exists."
            }
        }
    }

    static let recordingSettings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
    ]

    private var selectedInput: MicrophoneRecording?
    private var recorder: AVAudioRecorder?
    private var currentURL: URL?

    var currentPowerLevels: AudioPowerLevels {
        if let selectedInput { return selectedInput.levels }
        guard let recorder else { return .zero }

        recorder.updateMeters()
        return AudioPowerLevels(
            average: AudioLevelNormalizer.normalizedLevel(
                fromDecibels: recorder.averagePower(forChannel: 0)
            ),
            peak: AudioLevelNormalizer.normalizedLevel(
                fromDecibels: recorder.peakPower(forChannel: 0)
            )
        )
    }

    func start(microphoneID: String? = nil) async throws {
        guard await requestMicrophoneAccess() else {
            throw RecorderError.microphonePermissionDenied
        }

        let audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("flint-\(UUID().uuidString)")
            .appendingPathExtension("m4a")

        var started = false
        defer { if !started { try? FileManager.default.removeItem(at: audioURL) } }

        if let microphoneID {
            selectedInput = try MicrophoneRecording(deviceID: microphoneID, url: audioURL, settings: Self.recordingSettings)
            started = true
            return
        }

        let recorder = try AVAudioRecorder(url: audioURL, settings: Self.recordingSettings)
        recorder.delegate = self
        recorder.isMeteringEnabled = true
        recorder.prepareToRecord()

        guard recorder.record() else {
            throw RecorderError.recorderDidNotStart
        }

        self.recorder = recorder
        currentURL = audioURL
        started = true
    }

    func stop() throws -> URL {
        if let selectedInput {
            self.selectedInput = nil
            return try selectedInput.stop()
        }
        guard let recorder, let currentURL else {
            throw RecorderError.notRecording
        }

        recorder.stop()
        self.recorder = nil
        self.currentURL = nil
        return currentURL
    }

    private func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}

enum AudioLevelNormalizer {
    static func normalizedLevel(fromDecibels decibels: Float, floor: Float = -60, ceiling: Float = 0) -> Float {
        guard floor < ceiling else { return 0 }

        if decibels.isNaN {
            return 0
        }

        if decibels == Float.infinity {
            return 1
        }

        if decibels == -Float.infinity {
            return 0
        }

        let level = (decibels - floor) / (ceiling - floor)
        return min(max(level, 0), 1)
    }
}
