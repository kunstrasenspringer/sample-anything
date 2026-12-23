import AVFoundation

/// The most recent stretch of audio, in memory only.
struct RollingBuffer {
    static let limit = 30.0
    private(set) var buffers: [AVAudioPCMBuffer] = []
    private var seconds = 0.0

    mutating func append(_ buffer: AVAudioPCMBuffer) {
        buffers.append(buffer)
        seconds += buffer.seconds
        while let first = buffers.first, seconds - first.seconds >= Self.limit {
            seconds -= first.seconds
            buffers.removeFirst()
        }
    }
}

private extension AVAudioPCMBuffer {
    var seconds: Double { Double(frameLength) / format.sampleRate }
}
