import AudioToolbox
import CoreAudio
import Foundation

/// Suit le volume de la sortie audio actuelle (API publique d'Apple).
@MainActor
final class VolumeWatcher {
    /// Niveau 0...1, à zéro si le son est coupé.
    var changed: (Double) -> Void = { _ in }
    private var device = AudioObjectID(0)
    private var listener: AudioObjectPropertyListenerBlock?
    private var last: Double?
    /// Volume actuel, de 0 à 1 (1 si la sortie ne le dit pas).
    var current: Double { last ?? 1 }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func output() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    private static func read(_ id: AudioObjectID) -> Double? {
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                           kAudioDevicePropertyScopeOutput)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        var muteAddr = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var mute: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        let muted = AudioObjectGetPropertyData(id, &muteAddr, 0, nil, &muteSize, &mute) == noErr && mute != 0
        return muted ? 0 : Double(value)
    }

    func start() {
        follow()
        // La sortie change quand on branche un casque : on suit la nouvelle.
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) {
            [weak self] _, _ in MainActor.assumeIsolated { self?.follow() }
        }
    }

    private func follow() {
        let selectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute]
        if let old = listener {
            for selector in selectors {
                var addr = Self.address(selector, kAudioDevicePropertyScopeOutput)
                AudioObjectRemovePropertyListenerBlock(device, &addr, .main, old)
            }
        }
        guard let id = Self.output() else { return }
        device = id
        last = Self.read(id)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.soon() }
        }
        for selector in selectors {
            var addr = Self.address(selector, kAudioDevicePropertyScopeOutput)
            AudioObjectAddPropertyListenerBlock(id, &addr, .main, block)
        }
        listener = block
    }

    private var asked = false

    /// Plusieurs annonces à la suite : une seule lecture.
    private func soon() {
        guard !asked else { return }
        asked = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000)
            self?.asked = false
            self?.report()
        }
    }

    private func report() {
        guard let now = Self.read(device) else { return }
        if let old = last, abs(old - now) < 0.001 { return }
        last = now
        changed(now)
    }
}
