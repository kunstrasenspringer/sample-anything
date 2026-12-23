import AVFoundation
import CoreAudio

struct AudioError: LocalizedError {
    let action: String
    let status: OSStatus
    var errorDescription: String? { "Could not \(action) (Core Audio error \(status))." }
}

private func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw AudioError(action: action, status: status) }
}

/// Captures what the Mac or a single app plays, upstream of the output device. The result is the same
/// for speakers, headphones or Bluetooth, and does not depend on the output volume.
///
/// Call `start` and `stop` on `queue` only.
final class SystemAudioTap {
    let queue: DispatchQueue
    /// Called on `queue` with a buffer the receiver owns.
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    /// Called on `queue` if capture breaks and can't be restored.
    var onError: ((Error) -> Void)?

    /// Bundle identifier of the only app to capture, or nil for everything.
    private(set) var source: String?

    private var running = false
    private var description: CATapDescription?
    private var processListener: AudioObjectPropertyListenerBlock?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private let ioQueue = DispatchQueue(label: "sample-anything.io", qos: .userInteractive)
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var formatListener: AudioObjectPropertyListenerBlock?

    private static var defaultOutput = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private static var tapFormat = AudioObjectPropertyAddress(
        mSelector: kAudioTapPropertyFormat,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    init(queue: DispatchQueue) { self.queue = queue }

    func start() throws {
        guard !running else { return }
        do { try open() } catch { close(); throw error }
        running = true

        // Plugging in headphones etc. changes the output device: reopen so capture continues.
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.reopen() }
        deviceListener = listener
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutput, queue, listener)

        let processes: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.updateProcesses() }
        processListener = processes
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &AudioApps.processList, queue, processes)
        updateProcesses()  // catches changes since `open`
    }

    func setSource(_ bundleID: String?) {
        guard bundleID != source else { return }
        source = bundleID
        reopen()
    }

    /// Apps start and end audio processes at any time, so keep a single-app tap up to date.
    private func updateProcesses() {
        guard running, let source, let description else { return }
        let processes = AudioApps.processes(of: source)
        guard processes != description.processes else { return }
        description.processes = processes
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyDescription,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = Unmanaged.passUnretained(description)
        let status = AudioObjectSetPropertyData(
            tapID, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value)
        if status != noErr { reopen() }
    }

    func stop() {
        guard running else { return }
        running = false
        if let deviceListener {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &Self.defaultOutput, queue, deviceListener)
        }
        deviceListener = nil
        if let processListener {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &AudioApps.processList, queue, processListener)
        }
        processListener = nil
        close()
    }

    /// Core Audio keeps the Mac awake while a device runs. That is right for a recording,
    /// but not when only the rolling buffer is on.
    func setSleepAllowed(_ allowed: Bool) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertySleepingIsAllowed,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = allowed ? 1 : 0
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                   UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private func reopen() {
        guard running else { return }
        close()
        do { try open() } catch {
            stop()
            onError?(error)
        }
    }

    private func open() throws {
        let description = if let source {
            CATapDescription(stereoMixdownOfProcesses: AudioApps.processes(of: source))
        } else {
            CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        }
        self.description = description
        description.name = "Sample Anything"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tapID), "tap the system audio")

        guard let format = try readFormat() else {
            throw AudioError(action: "read the system audio format", status: kAudioHardwareUnsupportedOperationError)
        }
        self.format = format

        // A tap is read through an aggregate device. It holds only the tap, no real hardware.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Sample Anything",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID),
                  "create the capture device")

        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, ioQueue) {
            [weak self] _, input, _, _, _ in
            guard let self, let copy = Self.copy(input, format: format) else { return }
            // Hand over right away, so slow disks never stall the audio callback.
            self.queue.async { if self.running { self.onBuffer?(copy) } }
        }, "read from the capture device")
        try check(AudioDeviceStart(aggregateID, ioProcID), "start capturing")

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.running, let now = try? self.readFormat(), now != self.format else { return }
            self.reopen()
        }
        formatListener = listener
        AudioObjectAddPropertyListenerBlock(tapID, &Self.tapFormat, queue, listener)
    }

    private func close() {
        if let formatListener {
            AudioObjectRemovePropertyListenerBlock(tapID, &Self.tapFormat, queue, formatListener)
        }
        formatListener = nil
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func readFormat() throws -> AVAudioFormat? {
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tapID, &Self.tapFormat, 0, nil, &size, &asbd),
                  "read the system audio format")
        return AVAudioFormat(streamDescription: &asbd)
    }

    private static func copy(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        guard let first = source.first, bytesPerFrame > 0 else { return nil }
        let frames = first.mDataByteSize / bytesPerFrame
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        for (from, to) in zip(source, UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)) {
            guard let src = from.mData, let dst = to.mData else { continue }
            memcpy(dst, src, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return buffer
    }
}
