import AVFoundation
import Observation

/// Recording state for the UI. Lives on the main thread; audio work happens on `queue`.
@Observable
final class Recorder {
    enum State { case idle, starting, recording }

    private(set) var state = State.idle
    private(set) var seconds = 0.0
    private(set) var level: Float = 0
    var message: String?
    /// True if the last capture was pure silence, which is what macOS delivers without permission.
    private(set) var wasSilent = false

    @ObservationIgnored var onFinish: ((URL) -> Void)?
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let queue = DispatchQueue(label: "sample-anything.recorder", qos: .userInitiated)
    @ObservationIgnored private let tap: SystemAudioTap
    @ObservationIgnored private var writer: SampleWriter?  // on `queue` only
    @ObservationIgnored private var target: (url: URL, format: SampleFormat)?  // on `queue` only
    @ObservationIgnored private var rolling: RollingBuffer?  // on `queue` only; nil when turned off
    @ObservationIgnored private var timer: Timer?

    init() {
        tap = SystemAudioTap(queue: queue)
        tap.onBuffer = { [weak self] in self?.receive($0) }
        tap.onError = { [weak self] in self?.captureFailed($0) }
    }

    /// Captures only the app with this bundle identifier, or everything if nil.
    func setSource(_ bundleID: String?) {
        queue.async { [self] in
            guard bundleID != tap.source else { return }
            // Don't let a grab mix sound from the old and the new source.
            if rolling != nil { rolling = RollingBuffer() }
            tap.setSource(bundleID)
        }
    }

    /// Turns the rolling buffer behind `grabLast` on or off.
    func setKeepsLast(_ on: Bool) {
        queue.async { [self] in
            guard on != (rolling != nil) else { return }
            rolling = on ? RollingBuffer() : nil
            do { try updateTap() } catch { captureFailed(error) }
        }
    }

    /// Saves what the rolling buffer holds, up to 30 seconds. `completion` runs on the main
    /// thread with the new file, or nil if nothing was saved.
    func grabLast(format: SampleFormat, completion: @escaping (URL?) -> Void) {
        queue.async { [self] in
            var saved: URL?, silent = false, problem: String?
            if let buffers = rolling?.buffers, let first = buffers.first {
                do {
                    let url = try Library.newURL(format: format)
                    do {
                        let writer = try SampleWriter(url: url, format: format, sampleRate: first.format.sampleRate)
                        for buffer in buffers { try writer.write(buffer) }
                        silent = writer.loudest == 0
                    } catch {
                        try? FileManager.default.removeItem(at: url)
                        throw error
                    }
                    if silent { try? FileManager.default.removeItem(at: url) } else { saved = url }
                } catch { problem = error.localizedDescription }
            } else {
                problem = rolling == nil ? "Turn on “Keep last 30 seconds” first." : "Nothing captured yet."
            }
            DispatchQueue.main.async { [self] in
                message = problem
                wasSilent = silent
                completion(saved)
            }
        }
    }

    private func receive(_ buffer: AVAudioPCMBuffer) {
        rolling?.append(buffer)
        guard let target else { return }
        do {
            if writer == nil {
                writer = try SampleWriter(url: target.url, format: target.format, sampleRate: buffer.format.sampleRate)
            }
            try writer?.write(buffer)
        } catch { finish(error: error) }
    }

    /// Capture runs while recording or while the rolling buffer is on.
    private func updateTap() throws {
        tap.setSleepAllowed(target == nil)
        if target != nil || rolling != nil { try tap.start() } else { tap.stop() }
    }

    private func captureFailed(_ error: Error) {
        if rolling != nil { rolling = RollingBuffer() }
        if target != nil { return finish(error: error) }
        DispatchQueue.main.async { self.message = error.localizedDescription }
    }

    func toggle(format: SampleFormat) {
        switch state {
        case .idle: start(format: format)
        case .recording: stop()
        case .starting: break
        }
    }

    func start(format: SampleFormat) {
        guard state == .idle else { return }
        state = .starting
        seconds = 0
        level = 0
        message = nil
        wasSilent = false
        onChange?()

        // Off the main thread: the first start can block on the macOS permission dialog.
        queue.async { [self] in
            do {
                target = (try Library.newURL(format: format), format)
                try updateTap()
                DispatchQueue.main.async { [self] in
                    guard state == .starting else { return }
                    state = .recording
                    let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
                    RunLoop.main.add(timer, forMode: .common)
                    self.timer = timer
                    onChange?()
                }
            } catch { finish(error: error) }
        }
    }

    func stop() {
        queue.async { self.finish(error: nil) }
    }

    /// Finishes the file before returning; for quitting.
    func stopAndWait() {
        queue.sync {
            tap.stop()
            writer = nil
        }
    }

    private func finish(error: Error?) {
        target = nil
        try? updateTap()
        let url = writer?.url
        let silent = writer.map { $0.loudest == 0 } ?? false
        writer = nil  // closes the file
        DispatchQueue.main.async { [self] in
            guard state != .idle else { return }
            timer?.invalidate()
            timer = nil
            state = .idle
            level = 0
            wasSilent = silent
            if let error {
                message = error.localizedDescription
            } else if url == nil {
                message = "No sound arrived, so nothing was saved."
            }
            if let url { onFinish?(url) }
            onChange?()
        }
    }

    private func poll() {
        queue.async { [weak self] in
            guard let self, let writer else { return }
            let seconds = writer.seconds, peak = writer.takePeak()
            DispatchQueue.main.async {
                guard self.state == .recording else { return }
                self.seconds = seconds
                self.level = max(peak, self.level * 0.7)
                self.onChange?()
            }
        }
    }
}
