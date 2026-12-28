import AudioToolbox
import CoreAudio
import Foundation

/// Écoute le son d'une app (Musique ou Spotify) pour faire bouger les barres.
/// Le son est analysé à la volée : rien n'est enregistré ni envoyé.
/// macOS demande l'autorisation « enregistrement du son système » la première fois.
@available(macOS 14.2, *)
final class MusicTap: @unchecked Sendable {
    private static let none = AudioObjectID(kAudioObjectUnknown)
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private let control = DispatchQueue(label: "local.lucarne.ecoute")
    private let audio = DispatchQueue(label: "local.lucarne.ecoute.son", qos: .userInteractive)

    // Partagé entre les fils, sous verrou.
    private let lock = NSLock()
    private var latest = [Float](repeating: 0, count: Spectrum.count)
    private var heard: TimeInterval = 0
    private var alive: TimeInterval = 0      // dernier échantillon qui n'était pas zéro
    private var received = 0
    private var step = 1
    private var calm = false
    private var size: UInt32 = 0
    private var stage = "rien"

    // Sur la file `audio` seulement.
    private var samples: [Float] = []
    private var fresh = 0     // échantillons arrivés depuis la dernière analyse
    private var sampleRate = 48_000.0
    private var scale = BarScale()

    // Sur la file `control` seulement.
    private var tap = MusicTap.none
    private var device = MusicTap.none
    private var proc: AudioDeviceIOProcID?
    private var usual: UInt32 = 0      // la taille des paquets que macOS avait choisie

    /// Branche l'écoute sur ces processus. `done` reçoit vrai si le branchement a réussi.
    func start(_ processes: [AudioObjectID], sturdy: Bool = false, done: @escaping @Sendable (Bool) -> Void) {
        control.async { [self] in
            close()
            done(open(processes, sturdy))
        }
    }

    /// Branche l'écoute sur les apps dont l'identifiant commence par `prefix`.
    /// Même la recherche se fait hors du fil principal : tant que macOS attend
    /// l'autorisation, Core Audio peut ne pas répondre.
    /// `sturdy` : macOS rattrape l'écart entre l'horloge de l'écoute et celle de la sortie. Ce calcul coûte à chaque
    /// instant et ne sert à rien pour des barres : on ne le demande que si l'écoute simple n'entend rien.
    func start(prefix: String, sturdy: Bool = false, done: @escaping @Sendable (Bool) -> Void) {
        control.async { [self] in
            close()
            done(open(Self.processes(bundlePrefix: prefix), sturdy))
        }
    }

    /// N'analyse qu'un paquet sur `count` : moins de calcul sur batterie.
    func setStep(_ count: Int) {
        lock.lock()
        step = max(1, count)
        lock.unlock()
    }

    /// Sur batterie, macOS nous remet le son par gros paquets : il réveille l'app 23 fois par seconde au lieu de 94.
    /// Ce réglage ne concerne que notre écoute, pas ce qu'on entend.
    func setCalm(_ on: Bool) {
        lock.lock()
        let changed = calm != on
        calm = on
        lock.unlock()
        if changed { control.async { [self] in pack() } }
    }

    /// La taille des paquets, d'après `calm`. Si macOS la refuse, rien ne change.
    private func pack() {
        guard device != Self.none else { return }
        lock.lock()
        let calm = self.calm
        lock.unlock()
        var property = Self.address(kAudioDevicePropertyBufferFrameSize)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var current: UInt32 = 0
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &current) == noErr else { return }
        if usual == 0 { usual = current }
        var wanted = calm ? Spectrum.packet(sampleRate: audio.sync { sampleRate }) : usual
        var limits = AudioValueRange()
        var about = Self.address(kAudioDevicePropertyBufferFrameSizeRange)
        var room = UInt32(MemoryLayout<AudioValueRange>.size)
        if AudioObjectGetPropertyData(device, &about, 0, nil, &room, &limits) == noErr, limits.mMaximum >= 1 {
            wanted = min(max(wanted, UInt32(limits.mMinimum)), UInt32(limits.mMaximum))
        }
        if wanted != current, AudioObjectSetPropertyData(device, &property, 0, nil, size, &wanted) != noErr { wanted = current }
        lock.lock()
        self.size = wanted
        lock.unlock()
    }

    /// La taille des paquets demandée, pour l'essai. Ne jamais attendre la file `control` depuis le fil principal :
    /// Core Audio a parfois besoin de lui pour finir.
    var packet: UInt32 {
        lock.lock()
        defer { lock.unlock() }
        return size
    }

    func stop() {
        control.async { [self] in close(); reached("débranché") }
    }

    /// Dernières barres, et temps écoulé depuis le dernier son entendu (infini tant que rien n'a été entendu).
    /// `dead` : depuis quand il n'arrive que des zéros. Même un passage très doux n'est pas fait de zéros.
    func read() -> (bars: [Float], quiet: TimeInterval, dead: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        return (latest, heard == 0 ? .infinity : now - heard, alive == 0 ? .infinity : now - alive)
    }

    /// Jusqu'où le branchement est allé, pour l'essai automatique.
    var progress: String {
        lock.lock()
        defer { lock.unlock() }
        return stage
    }

    private func reached(_ step: String) {
        lock.lock()
        stage = step
        lock.unlock()
        Self.journal?(step)
    }

    /// Pour les essais : chaque étape du branchement.
    nonisolated(unsafe) static var journal: ((String) -> Void)?

    /// Nombre de paquets de son reçus, pour l'essai automatique.
    var blocks: Int {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    private func open(_ processes: [AudioObjectID], _ sturdy: Bool) -> Bool {
        guard !processes.isEmpty else { return false }
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.muteBehavior = .unmuted   // le son continue de sortir normalement
        description.isPrivate = true
        var newTap = Self.none
        reached("création de l'écoute")
        guard AudioHardwareCreateProcessTap(description, &newTap) == noErr else { return false }
        tap = newTap
        reached("recherche de la sortie audio")
        guard let output = Self.outputUID() else { close(); return false }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Lucarne",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: sturdy,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var newDevice = Self.none
        reached("création de l'appareil d'écoute")
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newDevice) == noErr else {
            close()
            return false
        }
        device = newDevice
        let rate = Self.rate(of: tap)
        audio.sync {
            samples.removeAll(keepingCapacity: true)
            fresh = 0
            sampleRate = rate
            scale = BarScale()
        }
        usual = 0
        pack()
        reached("préparation de la lecture")
        let created = AudioDeviceCreateIOProcIDWithBlock(&proc, device, audio) { [weak self] _, input, _, _, _ in
            self?.hear(input)
        }
        reached("démarrage")   // c'est ici que macOS peut demander l'autorisation
        guard created == noErr, proc != nil, AudioDeviceStart(device, proc) == noErr else {
            close()
            return false
        }
        reached("branché")
        return true
    }

    private func close() {
        if device != Self.none {
            if let proc = proc {
                AudioDeviceStop(device, proc)
                AudioDeviceDestroyIOProcID(device, proc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != Self.none { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = Self.none
        tap = Self.none
        lock.lock()
        latest = [Float](repeating: 0, count: Spectrum.count)
        heard = 0
        alive = 0
        lock.unlock()
    }

    private func hear(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // Le flux de l'écoute vient après les éventuelles entrées de la sortie audio.
        guard let buffer = buffers.last, let data = buffer.mData else { return }
        let channels = max(1, Int(buffer.mNumberChannels))
        let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float32>.size * channels)
        let values = data.assumingMemoryBound(to: Float32.self)
        var living = false
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels { sum += values[frame * channels + channel] }
            if sum != 0 { living = true }
            samples.append(sum / Float(channels))
        }
        var result: [Float]?
        var loud = false
        fresh += frames
        lock.lock()
        let every = step
        lock.unlock()
        if samples.count >= Spectrum.size && fresh >= Spectrum.hop * every {
            loud = samples.suffix(fresh).contains { abs($0) > 0.0005 }
            let fall = 0.15 * Float(min(fresh, Spectrum.size)) / Float(Spectrum.size)
            result = scale.heights(Spectrum.levels(samples, sampleRate: sampleRate), fall: fall)
            samples.removeFirst(samples.count - Spectrum.size)
            fresh = 0
        }
        lock.lock()
        received += 1
        if let result = result { latest = result }
        if loud { heard = ProcessInfo.processInfo.systemUptime }
        if living { alive = ProcessInfo.processInfo.systemUptime }
        lock.unlock()
    }

    // MARK: Ce que Core Audio sait

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Les processus qui ont du son et dont l'identifiant commence par `prefix`.
    static func processes(bundlePrefix prefix: String) -> [AudioObjectID] {
        var property = address(kAudioHardwarePropertyProcessObjectList)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &list) == noErr else { return [] }
        return list.filter { text($0, kAudioProcessPropertyBundleID)?.hasPrefix(prefix) == true }
    }

    /// Le processus audio d'un numéro de processus.
    static func process(pid: pid_t) -> AudioObjectID? {
        var property = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var found = none
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            system, &property, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &found)
        return status == noErr && found != none ? found : nil
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func outputUID() -> String? {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = none
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &id) == noErr, id != none else {
            return nil
        }
        return text(id, kAudioDevicePropertyDeviceUID)
    }

    private static func rate(of tap: AudioObjectID) -> Double {
        var property = address(kAudioTapPropertyFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &property, 0, nil, &size, &format) == noErr,
              format.mSampleRate > 0 else { return 48_000 }
        return format.mSampleRate
    }
}
