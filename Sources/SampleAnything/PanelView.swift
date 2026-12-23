import SwiftUI

func timeString(_ seconds: Double) -> String {
    let s = Int(seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

struct PanelView: View {
    let recorder: Recorder
    let library: Library
    let loginItem: LoginItem
    let toggle: () -> Void
    let grab: () -> Void
    @AppStorage("keepLast") private var keepLast = true
    @AppStorage("format") private var format = SampleFormat.wav
    /// Bundle identifier of the app to record; empty for all apps.
    @AppStorage("source") private var source = ""
    @AppStorage("sourceName") private var sourceName = ""
    @State private var renaming: URL?
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    private var recording: Bool { recorder.state == .recording }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            sourcePicker
            recordButton
            if recording { meter }
            grabControls
            notices
            Divider()
            if library.samples.isEmpty {
                Text("Your samples will appear here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(library.samples) { row($0) } }
                }
                .frame(height: min(CGFloat(library.samples.count) * 44, 264))
            }
            Divider()
            Toggle("Start at login", isOn: Binding(
                get: { loginItem.isOn },
                set: { on in attempt { try loginItem.set(on) } }))
                .toggleStyle(.checkbox)
            footer
        }
        .padding(14)
        .frame(width: 320)
    }

    private var sourcePicker: some View {
        Picker("Record from", selection: $source) {
            Text("All Apps").tag("")
            Divider()
            // Keep the chosen app listed while it isn't using audio.
            if !source.isEmpty, !library.apps.contains(where: { $0.id == source }) {
                Text(sourceName.isEmpty ? source : sourceName).tag(source)
            }
            ForEach(library.apps) { Text($0.name).tag($0.id) }
        }
        .disabled(recorder.state != .idle)
        .help("Lists apps that are using audio. If one is missing, play something in it and reopen this panel.")
        .onChange(of: source) {
            sourceName = library.apps.first { $0.id == source }?.name ?? ""
            recorder.setSource(source.isEmpty ? nil : source)
        }
    }

    private var recordButton: some View {
        Button(action: toggle) {
            HStack {
                Image(systemName: recording ? "stop.fill" : "record.circle")
                Text(recording ? "Stop" : recorder.state == .starting ? "Starting…" : "Record")
                Spacer()
                Text(recording ? timeString(recorder.seconds) : "⌃⌥⌘R").monospacedDigit().opacity(0.8)
            }
            .fontWeight(.semibold)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.red)
        .disabled(recorder.state == .starting)
    }

    private var grabControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: grab) {
                HStack {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("Save Last 30 Seconds")
                    Spacer()
                    Text("⌃⌥⌘S").opacity(0.8)
                }
                .padding(.vertical, 4)
            }
            .controlSize(.large)
            .disabled(!keepLast)
            Toggle("Keep last 30 seconds", isOn: $keepLast)
                .toggleStyle(.checkbox)
                .help("Listens all the time, but keeps the sound in memory only until you save it.")
                .onChange(of: keepLast) { recorder.setKeepsLast(keepLast) }
        }
    }

    private var meter: some View {
        // -60…0 dB
        let fraction = CGFloat(max(0, min(1, 1 + 20 * log10(max(recorder.level, 1e-6)) / 60)))
        return GeometryReader { geo in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(.green).frame(width: geo.size.width * fraction)
                }
        }
        .frame(height: 5)
        .animation(.linear(duration: 0.1), value: fraction)
        .accessibilityLabel("Input level")
    }

    @ViewBuilder private var notices: some View {
        if let message = recorder.message {
            Label(message, systemImage: "exclamationmark.triangle").font(.callout)
        }
        if recorder.wasSilent {
            VStack(alignment: .leading, spacing: 6) {
                Label("Only silence was captured. If something was playing, check “Record from” above and allow Sample Anything under “System Audio Recording”.",
                      systemImage: "speaker.slash")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }
        }
    }

    private func row(_ sample: Sample) -> some View {
        HStack(spacing: 10) {
            Button { library.togglePlay(sample) } label: {
                Image(systemName: library.playing == sample.url ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)
            .disabled(recorder.state != .idle)
            .accessibilityLabel(library.playing == sample.url ? "Stop" : "Play")

            VStack(alignment: .leading, spacing: 1) {
                if renaming == sample.url {
                    TextField("Name", text: $newName)
                        .focused($nameFocused)
                        .onSubmit {
                            attempt { try library.rename(sample, to: newName) }
                            renaming = nil
                        }
                        .onExitCommand { renaming = nil }
                } else {
                    Text(sample.name).lineLimit(1).truncationMode(.middle)
                }
                Text("\(timeString(sample.seconds)) · \(sample.url.pathExtension.uppercased())")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            Menu {
                Button("Rename") {
                    newName = sample.name
                    renaming = sample.url
                    DispatchQueue.main.async { nameFocused = true }
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([sample.url]) }
                Divider()
                Button("Move to Trash", role: .destructive) { attempt { try library.trash(sample) } }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More")
        }
        .frame(height: 42)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: sample.url as NSURL) }
        .help("Drag into Finder or your music app")
    }

    private var footer: some View {
        HStack {
            Picker("Format", selection: $format) {
                ForEach(SampleFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(recorder.state != .idle)
            Spacer()
            Button("Folder") {
                try? FileManager.default.createDirectory(at: Library.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(Library.folder)
            }
            Button("Quit") { NSApp.terminate(nil) }
        }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { recorder.message = error.localizedDescription }
    }
}
