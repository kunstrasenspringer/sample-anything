import AppKit
import Carbon.HIToolbox
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let recorder = Recorder()
    private let library = Library()
    private let loginItem = LoginItem()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var hotKeys: [EventHotKeyRef?] = []
    private var flash: String?
    private var format: SampleFormat {
        UserDefaults.standard.string(forKey: "format").flatMap(SampleFormat.init) ?? .wav
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let button = statusItem.button!
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        let host = NSHostingController(rootView: PanelView(
            recorder: recorder, library: library, loginItem: loginItem, toggle: { [unowned self] in toggle() },
            grab: { [unowned self] in grab() }))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient

        recorder.onChange = { [unowned self] in updateButton() }
        recorder.onFinish = { [unowned self] _ in library.reload() }
        updateButton()
        registerHotKeys()
        UserDefaults.standard.register(defaults: ["keepLast": true])
        if let source = UserDefaults.standard.string(forKey: "source"), !source.isEmpty {
            recorder.setSource(source)
        }
        recorder.setKeepsLast(UserDefaults.standard.bool(forKey: "keepLast"))

        // For testing and scripts: `--record <seconds>` records once and quits,
        // `--grab <seconds>` waits, saves the last 30 seconds and quits.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--grab"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
                recorder.grabLast(format: format) { _ in NSApp.terminate(nil) }
            }
        }
        if let i = args.firstIndex(of: "--record"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            recorder.onFinish = { _ in NSApp.terminate(nil) }
            toggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in recorder.stop() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        recorder.stopAndWait()
    }

    private func toggle() {
        library.stopPlaying()
        recorder.toggle(format: format)
    }

    private func grab() {
        recorder.grabLast(format: format) { [self] url in
            library.reload()
            // The panel may be closed, so confirm in the menu bar.
            flash = url == nil ? " Nothing saved" : " Saved"
            updateButton()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                flash = nil
                updateButton()
            }
        }
    }

    /// Like the macOS screen recorder: while recording, a click on the icon stops.
    /// A right-click always just opens the panel.
    @objc private func clicked() {
        if popover.isShown { return popover.performClose(nil) }
        if recorder.state == .recording, NSApp.currentEvent?.type != .rightMouseUp { recorder.stop() }
        showPanel()
    }

    private func showPanel() {
        guard let button = statusItem.button else { return }
        library.reload()
        library.reloadApps()
        loginItem.refresh()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let recording = recorder.state == .recording
        let title = flash ?? (recording ? " " + timeString(recorder.seconds) : "")
        if button.title != title { button.title = title }
        let label = recording ? "Stop recording" : "Sample Anything"
        guard button.image == nil || button.toolTip != label else { return }
        button.toolTip = label
        let image = NSImage(systemSymbolName: recording ? "stop.circle.fill" : "waveform.circle",
                            accessibilityDescription: label)
        button.image = recording
            ? image?.withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            : image
    }

    /// ⌃⌥⌘R records and ⌃⌥⌘S saves the last 30 seconds, from any app. Carbon hot keys need no Accessibility permission.
    private func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            let app = Unmanaged<AppDelegate>.fromOpaque(context!).takeUnretainedValue()
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if id.id == 1 { app.toggle() } else { app.grab() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        for (id, key) in [(1, kVK_ANSI_R), (2, kVK_ANSI_S)] {
            var hotKey: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey),
                                EventHotKeyID(signature: 0x53414D50, id: UInt32(id)),
                                GetApplicationEventTarget(), 0, &hotKey)
            hotKeys.append(hotKey)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
