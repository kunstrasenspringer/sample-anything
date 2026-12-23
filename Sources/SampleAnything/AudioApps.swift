import AppKit
import CoreAudio

struct AudioApp: Identifiable, Hashable {
    let id: String  // bundle identifier
    let name: String
}

/// Finds out which apps use audio. Browsers and others play sound from helper processes,
/// so each process is traced back to the app it belongs to.
enum AudioApps {
    static var processList = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    /// Apps that currently have audio open, sorted by name.
    static func running() -> [AudioApp] {
        let own = Bundle.main.bundleIdentifier
        let apps = processes().compactMap { process -> AudioApp? in
            guard let app = owner(of: process), isUserFacing(app),
                  let id = app.bundleIdentifier, id != own else { return nil }
            return AudioApp(id: id, name: app.localizedName ?? id)
        }
        return Set(apps).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Leaves out background services such as Control Center.
    private static func isUserFacing(_ app: NSRunningApplication) -> Bool {
        switch app.activationPolicy {
        case .regular: true
        case .accessory: app.bundleURL?.path.hasPrefix("/System/Library/") == false
        default: false
        }
    }

    /// The Core Audio process objects belonging to an app, helpers included.
    static func processes(of bundleID: String) -> [AudioObjectID] {
        processes().filter { owner(of: $0)?.bundleIdentifier == bundleID }.sorted()
    }

    private static func processes() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &processList, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &processList, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func owner(of process: AudioObjectID) -> NSRunningApplication? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &pid) == noErr, pid > 0 else { return nil }
        if let responsiblePID, case let owner = responsiblePID(pid), owner > 0,
           let app = NSRunningApplication(processIdentifier: owner), app.bundleIdentifier != nil {
            return app
        }
        return NSRunningApplication(processIdentifier: pid)
    }

    /// Not public API, but the only way to tell that a WebKit process plays for Safari.
    /// If it ever disappears, only sound from such helper processes is missed.
    private static let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),  // RTLD_DEFAULT
                                 "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
    }()
}
