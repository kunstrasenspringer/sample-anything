import AVFoundation

enum SampleFormat: String, CaseIterable, Identifiable {
    case wav, m4a
    var id: Self { self }
    var title: String { self == .wav ? "WAV" : "M4A" }

    func settings(sampleRate: Double) -> [String: Any] {
        switch self {
        case .wav:
            [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
             AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        case .m4a:
            // AAC tops out at 48 kHz.
            [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: min(sampleRate, 48_000),
             AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
        }
    }
}

/// Writes captured buffers to one file, converting if the system format changes on the way.
/// The file is finished when the writer is released.
final class SampleWriter {
    let url: URL
    private(set) var seconds = 0.0
    private(set) var loudest: Float = 0
    private var peak: Float = 0
    private let file: AVAudioFile
    private var converter: AVAudioConverter?

    init(url: URL, format: SampleFormat, sampleRate: Double) throws {
        self.url = url
        file = try AVAudioFile(forWriting: url, settings: format.settings(sampleRate: sampleRate),
                               commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ buffer: AVAudioPCMBuffer) throws {
        let output = try convert(buffer)
        guard output.frameLength > 0 else { return }
        try file.write(from: output)
        seconds += Double(output.frameLength) / output.format.sampleRate
        if let channels = output.floatChannelData {
            for c in 0..<Int(output.format.channelCount) {
                for i in 0..<Int(output.frameLength) { peak = max(peak, abs(channels[c][i])) }
            }
        }
        loudest = max(loudest, peak)
    }

    /// The highest level since the last call.
    func takePeak() -> Float {
        defer { peak = 0 }
        return peak
    }

    private func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        let target = file.processingFormat
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw CocoaError(.featureUnsupported)
        }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            status.pointee = consumed ? .noDataNow : .haveData
            defer { consumed = true }
            return consumed ? nil : buffer
        }
        if let error { throw error }
        return output
    }
}
