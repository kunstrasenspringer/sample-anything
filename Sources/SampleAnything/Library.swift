import AVFoundation
import Observation

struct Sample: Identifiable, Equatable {
    let url: URL
    let date: Date
    let seconds: Double
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// The recordings folder, plus preview playback.
@Observable
final class Library: NSObject, AVAudioPlayerDelegate {
    static let folder = URL.musicDirectory.appending(path: "Sample Anything", directoryHint: .isDirectory)

    private(set) var samples: [Sample] = []
    private(set) var apps: [AudioApp] = []
    private(set) var playing: URL?
    @ObservationIgnored private var player: AVAudioPlayer?

    static func newURL(format: SampleFormat) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Sample \(formatter.string(from: .now))"
        var url = folder.appending(path: "\(base).\(format.rawValue)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(base) (\(n)).\(format.rawValue)")
            n += 1
        }
        return url
    }

    func reloadApps() { apps = AudioApps.running() }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        samples = files
            .filter { SampleFormat(rawValue: $0.pathExtension.lowercased()) != nil }
            .map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
            .prefix(30)
            .compactMap { url, date in
                guard let file = try? AVAudioFile(forReading: url) else { return nil }
                return Sample(url: url, date: date, seconds: Double(file.length) / file.fileFormat.sampleRate)
            }
    }

    func togglePlay(_ sample: Sample) {
        let wasPlaying = playing == sample.url
        stopPlaying()
        guard !wasPlaying, let player = try? AVAudioPlayer(contentsOf: sample.url) else { return }
        player.delegate = self
        player.play()
        self.player = player
        playing = sample.url
    }

    func stopPlaying() {
        player?.stop()
        player = nil
        playing = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if player === self.player { stopPlaying() }
    }

    func rename(_ sample: Sample, to name: String) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !clean.isEmpty, clean != sample.name else { return }
        if playing == sample.url { stopPlaying() }
        let target = Self.folder.appending(path: "\(clean).\(sample.url.pathExtension)")
        try FileManager.default.moveItem(at: sample.url, to: target)
        reload()
    }

    func trash(_ sample: Sample) throws {
        if playing == sample.url { stopPlaying() }
        try FileManager.default.trashItem(at: sample.url, resultingItemURL: nil)
        reload()
    }
}
