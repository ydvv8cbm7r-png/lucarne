import AppKit
import AudioToolbox
import CoreAudio
// Essaie plusieurs façons d'écouter le même son, une par lancement, et dit combien de paquets arrivent.
setvbuf(stdout, nil, _IONBF, 0)
let way = ProcessInfo.processInfo.environment["FACON"] ?? "base"
let from = ProcessInfo.processInfo.systemUptime
func say(_ text: String) { print(String(format: "ECOUTE %@ %.2f s : %@", way, ProcessInfo.processInfo.systemUptime - from, text)) }
let system = AudioObjectID(kAudioObjectSystemObject)
func about(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
func text(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
    var p = about(s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    return AudioObjectGetPropertyData(o, &p, 0, nil, &n, &v) == noErr ? v?.takeRetainedValue() as String? : nil
}
func number(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32 {
    var p = about(s), v: UInt32 = 0, n = UInt32(4); let e = AudioObjectGetPropertyData(o, &p, 0, nil, &n, &v); return e == noErr ? v : 0
}
final class Ear: @unchecked Sendable {
    let lock = NSLock(); var count = 0, frames = 0, peak: Float = 0
    func hear(_ input: UnsafePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var top: Float = 0, n = 0
        if let b = list.last, let d = b.mData { n = Int(b.mDataByteSize) / 4 / max(1, Int(b.mNumberChannels)); let v = d.assumingMemoryBound(to: Float.self); for i in 0..<Int(b.mDataByteSize) / 4 { top = max(top, abs(v[i])) } }
        lock.lock(); count += 1; frames = n; peak = max(peak, top); lock.unlock()
    }
}
let ear = Ear()
let control = DispatchQueue(label: "controle"), audio = DispatchQueue(label: "son", qos: .userInteractive)
var device = AudioObjectID(0)
func size(_ wanted: UInt32) {
    var p = about(kAudioDevicePropertyBufferFrameSize), v = wanted
    say("taille \(number(device, kAudioDevicePropertyBufferFrameSize)), on demande \(wanted)…")
    let e = AudioObjectSetPropertyData(device, &p, 0, nil, 4, &v)
    say("réponse \(e), taille \(number(device, kAudioDevicePropertyBufferFrameSize))")
}
control.async {
    var p = about(kAudioHardwarePropertyProcessObjectList), n = UInt32(0)
    AudioObjectGetPropertyDataSize(system, &p, 0, nil, &n)
    var all = [AudioObjectID](repeating: 0, count: Int(n) / 4)
    AudioObjectGetPropertyData(system, &p, 0, nil, &n, &all)
    let mine = all.filter { text($0, kAudioProcessPropertyBundleID)?.hasPrefix("com.apple.Music") == true }
    say("\(mine.count) processus à écouter sur \(all.count)")
    let what = CATapDescription(stereoMixdownOfProcesses: mine)
    what.uuid = UUID(); what.muteBehavior = .unmuted; what.isPrivate = true
    var tap = AudioObjectID(0)
    say("création de l'écoute : \(AudioHardwareCreateProcessTap(what, &tap))")
    var out = AudioObjectID(0), q = about(kAudioHardwarePropertyDefaultOutputDevice), m = UInt32(4)
    AudioObjectGetPropertyData(system, &q, 0, nil, &m, &out)
    let uid = text(out, kAudioDevicePropertyDeviceUID) ?? "?"
    var plan: [String: Any] = [kAudioAggregateDeviceNameKey: "Essai", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: !way.contains("sansderive"), kAudioSubTapUIDKey: what.uuid.uuidString]]]
    if !way.contains("seule") { plan[kAudioAggregateDeviceMainSubDeviceKey] = uid; plan[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]] }
    say("création de l'appareil : \(AudioHardwareCreateAggregateDevice(plan as CFDictionary, &device))")
    let before = way.contains("avant2048") ? 2048 : way.contains("avant1024") ? 1024 : way.contains("avant4096") ? 4096 : 0
    if before > 0 { size(UInt32(before)) }
    var proc: AudioDeviceIOProcID?
    if way.contains("direct") { say("lecture : \(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, i, _, _, _ in ear.hear(i) })") }
    else { say("lecture : \(AudioDeviceCreateIOProcIDWithBlock(&proc, device, audio) { _, i, _, _, _ in ear.hear(i) })") }
    say("démarrage : \(AudioDeviceStart(device, proc))")
    if way.contains("apres2048") { Thread.sleep(forTimeInterval: 1); size(2048) }
    // Seconde après seconde : le son arrive-t-il, et à quel niveau ?
    Thread.sleep(forTimeInterval: 1)
    var line = "", silent = 0, packets = 0
    let seconds = Int(ProcessInfo.processInfo.environment["DUREE"] ?? "40") ?? 40
    for _ in 0..<seconds {
        ear.lock.lock(); let from = ear.count; ear.peak = 0; ear.lock.unlock()
        Thread.sleep(forTimeInterval: 1)
        ear.lock.lock(); let k = ear.peak, n = ear.count - from; ear.lock.unlock()
        packets += n
        if k == 0 { silent += 1 }
        line += n == 0 ? "?" : k == 0 ? "." : k < 0.01 ? "-" : "#"
    }
    say("\(packets / seconds) paquets/s de \(ear.frames), muet \(silent) s sur \(seconds)  \(line)")
    exit(0)
}
NSApplication.shared.setActivationPolicy(.accessory)
NSApp.run()
