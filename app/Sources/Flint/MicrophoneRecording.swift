import AVFoundation
import AudioToolbox

/// AVAudioRecorder follows the macOS default. A dedicated input queue can bind
/// one recording to a device UID without changing the system input or output.
final class MicrophoneRecording {
    private let writer = DispatchQueue(label: "Flint.microphone.writer")
    private var queue: AudioQueueRef?
    private let sink: MicrophoneFileWriter
    private let device: AVCaptureDevice
    private let url: URL

    init(deviceID: String, url: URL, settings: [String: Any]) throws {
        self.url = url
        guard let device = AVCaptureDevice(uniqueID: deviceID), device.isConnected, device.hasMediaType(.audio) else {
            throw AudioRecorder.RecorderError.microphoneUnavailable
        }
        self.device = device
        let sink = try MicrophoneFileWriter(url: url, settings: settings)
        self.sink = sink
        var stream = sink.samples.format.streamDescription.pointee
        stream.mFormatFlags &= ~kAudioFormatFlagIsNonInterleaved
        var input: AudioQueueRef?
        let status = AudioQueueNewInputWithDispatchQueue(&input, &stream, 0, writer) {
            queue, buffer, _, _, _ in
            let bytes = Int(buffer.pointee.mAudioDataByteSize)
            guard sink.append(buffer.pointee.mAudioData, byteCount: bytes) else { return }
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
        guard status == noErr, let input else { throw AudioRecorder.RecorderError.recorderDidNotStart }
        queue = input
        var uid = deviceID as CFString
        let routed = withUnsafePointer(to: &uid) {
            AudioQueueSetProperty(input, kAudioQueueProperty_CurrentDevice, $0, UInt32(MemoryLayout<CFString>.size))
        }
        guard routed == noErr else { throw AudioRecorder.RecorderError.microphoneUnavailable }
        var metering: UInt32 = 1
        try check(AudioQueueSetProperty(input, kAudioQueueProperty_EnableLevelMetering, &metering, 4))
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            try check(AudioQueueAllocateBuffer(input, sink.samples.frameCapacity * stream.mBytesPerFrame, &buffer))
            guard let buffer else { throw AudioRecorder.RecorderError.recorderDidNotStart }
            try check(AudioQueueEnqueueBuffer(input, buffer, 0, nil))
        }
        try check(AudioQueueStart(input, nil))
    }

    var levels: AudioPowerLevels {
        guard let queue else { return .zero }
        var meter = AudioQueueLevelMeterState()
        var size = UInt32(MemoryLayout.size(ofValue: meter))
        guard AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentLevelMeterDB, &meter, &size) == noErr else {
            return .zero
        }
        return AudioPowerLevels(
            average: AudioLevelNormalizer.normalizedLevel(fromDecibels: meter.mAveragePower),
            peak: AudioLevelNormalizer.normalizedLevel(fromDecibels: meter.mPeakPower)
        )
    }

    func stop() throws -> URL {
        guard let queue else { throw AudioRecorder.RecorderError.notRecording }
        let status = AudioQueueStop(queue, true)
        dispose()
        guard status == noErr, !sink.failed, device.isConnected else {
            try? FileManager.default.removeItem(at: url)
            if !device.isConnected { throw AudioRecorder.RecorderError.microphoneUnavailable }
            throw AudioRecorder.RecorderError.recordingFailed
        }
        return url
    }

    private func check(_ status: OSStatus) throws {
        guard status == noErr else { throw AudioRecorder.RecorderError.recorderDidNotStart }
    }

    private func dispose() {
        guard let queue else { return }
        AudioQueueDispose(queue, true)
        self.queue = nil
        writer.sync { sink.finish() }
    }

    deinit {
        if queue != nil {
            dispose()
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// Only the serial input callback writes samples. It retains the sink rather than
// the queue owner so teardown cannot run on the writer queue.
final class MicrophoneFileWriter {
    let samples: AVAudioPCMBuffer
    private var file: AVAudioFile?
    private(set) var failed = false

    init(url: URL, settings: [String: Any]) throws {
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        // Reuse a 20 ms mono buffer across callbacks.
        guard format.channelCount == 1, format.commonFormat == .pcmFormatFloat32,
              let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 0.02))
        else { throw AudioRecorder.RecorderError.recorderDidNotStart }
        self.samples = samples
        self.file = file
    }

    func append(_ data: UnsafeRawPointer, byteCount: Int) -> Bool {
        let stride = MemoryLayout<Float>.size
        guard let file, !failed, byteCount >= 0, byteCount.isMultiple(of: stride),
              byteCount / stride <= samples.frameCapacity, let destination = samples.floatChannelData else {
            failed = true
            return false
        }
        if byteCount == 0 { return true }
        samples.frameLength = AVAudioFrameCount(byteCount / stride)
        memcpy(destination[0], data, byteCount)
        do {
            try file.write(from: samples)
            return true
        } catch {
            failed = true
            return false
        }
    }

    func finish() { file = nil }
}
