import AudioToolbox
import CoreAudio
import Foundation
import PoorRichardCore

/// Limits the volume of the sound output. A listener corrects a higher volume immediately.
///
/// macOS keeps the volume after the end of the app. The backup has the volume of the user for each device.
@MainActor final class VolumeLimit: RestrictionDriver {
    private let backup: RestrictionBackup
    private var limit: Float?
    /// The first volume of each device in this night. A later value is possibly an attempt to exceed the limit.
    private var originals: [String: Float] = [:]
    private var listened: AudioDeviceID?
    private var listener: AudioObjectPropertyListenerBlock?

    init(backup: RestrictionBackup) { self.backup = backup }

    var isAvailable: Bool { Sound.volume(Sound.output) != nil }

    func apply(level: Int) {
        limit = Float(level) / 100
        if listener == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.enforce() } }
            listener = block
            Sound.listen(AudioDeviceID(kAudioObjectSystemObject), Sound.outputAddress, block)
        }
        enforce()
    }

    private func enforce() {
        guard let limit, let listener else { return }
        let device = Sound.output
        if device != listened { // The user connected headphones, for example.
            if let listened { Sound.ignore(listened, Sound.volumeAddress, listener) }
            Sound.listen(device, Sound.volumeAddress, listener)
            listened = device
        }
        guard let volume = Sound.volume(device), let id = Sound.identifier(device) else { return }
        let original = backup.values.volumes[id]?.original ?? originals[id] ?? volume
        originals[id] = original
        guard volume > limit + 0.01 else { return }
        backup.values.volumes[id] = .init(original: original, limited: limit) // Before the change, for a crash between the two.
        Sound.setVolume(device, limit)
        backup.values.volumes[id]?.limited = Sound.volume(device) ?? limit
        appLog.info("volume limited from \(volume) to \(limit)")
    }

    func revert() {
        if let listener {
            if let listened { Sound.ignore(listened, Sound.volumeAddress, listener) }
            Sound.ignore(AudioDeviceID(kAudioObjectSystemObject), Sound.outputAddress, listener)
        }
        (listener, listened, limit) = (nil, nil, nil)
        originals = [:]
        for (id, saved) in backup.values.volumes {
            guard let device = Sound.device(id), let volume = Sound.volume(device) else { continue } // Not connected. Try again later.
            // If the user made the sound quieter after the limit, that volume stays.
            if abs(volume - saved.limited) < 0.02, saved.original > volume {
                Sound.setVolume(device, saved.original)
                appLog.info("volume restored to \(saved.original)")
            }
            backup.values.volumes[id] = nil
        }
    }
}

/// The parts of CoreAudio that the limit needs.
enum Sound {
    static let outputAddress = address(kAudioHardwarePropertyDefaultOutputDevice)
    /// The volume of the keyboard and of the Control Center.
    static let volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ start: T) -> T? {
        var address = address, value = start, size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    static var output: AudioDeviceID { read(AudioObjectID(kAudioObjectSystemObject), outputAddress, AudioDeviceID(0)) ?? 0 }

    /// Nil if the device has no volume that software can change, for example some monitors.
    static func volume(_ device: AudioDeviceID) -> Float? {
        var address = volumeAddress, canChange = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &canChange) == noErr, canChange.boolValue else { return nil }
        return read(device, volumeAddress, Float32(0))
    }

    static func setVolume(_ device: AudioDeviceID, _ volume: Float) {
        var address = volumeAddress, volume = volume
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
        if status != noErr { appLog.error("the volume did not change: \(status)") }
    }

    static func identifier(_ device: AudioDeviceID) -> String? {
        read(device, address(kAudioDevicePropertyDeviceUID), nil as Unmanaged<CFString>?)??.takeRetainedValue() as String?
    }

    static func device(_ identifier: String) -> AudioDeviceID? {
        var address = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return nil }
        return devices.first { self.identifier($0) == identifier }
    }

    static func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ block: @escaping AudioObjectPropertyListenerBlock) {
        var address = address
        AudioObjectAddPropertyListenerBlock(object, &address, .main, block)
    }

    static func ignore(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ block: @escaping AudioObjectPropertyListenerBlock) {
        var address = address
        AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
    }
}
