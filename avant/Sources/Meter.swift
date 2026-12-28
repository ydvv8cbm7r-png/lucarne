import AppKit
import CoreAudio

/// La hauteur des barres, à chaque image de l'écran : le son réel quand il est
/// accessible, un mouvement de secours sinon. Le volume du Mac règle leur amplitude.
/// Séparé du reste pour que seules les barres se redessinent à ce rythme.
@MainActor
final class LevelMeter: ObservableObject {
    @Published private(set) var bars = [Float](repeating: 0, count: Spectrum.count)

    /// Volume de la sortie, de 0 à 1.
    var volume: @MainActor () -> Double = { 1 }

    /// Identifiant de l'app écoutée, nil quand rien ne joue.
    private var player: String?
    private var listen = true
    /// Une analyse du son sur combien (batterie).
    var soundStep = 1 { didSet { if #available(macOS 14.2, *) { (tap as? MusicTap)?.setStep(soundStep) } } }
    /// L'écran qui donne la cadence.
    var screen: @MainActor () -> NSScreen? = { nil }
    private(set) lazy var clock = FrameClock { [weak self] elapsed in self?.tick(elapsed) }
    private var tap: AnyObject?
    private var connected = false
    /// Secondes avant le prochain essai de branchement.
    private var wait = 0.0
    /// Branchement en cours : macOS peut être en train de demander l'autorisation.
    private var pending = false
    /// Numéro du branchement, pour ignorer la réponse d'un branchement abandonné.
    private var attempt = 0
    /// Secondes passées depuis le branchement sans rien entendre.
    private var deaf = 0.0
    private var retries = 0
    /// Lecteur dont le vrai son a déjà été entendu : ses silences restent des silences.
    private var proven: String?

    init() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // Nouvelle sortie (casque branché) : l'écoute se rebranche dessus.
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) {
            [weak self] _, _ in MainActor.assumeIsolated { self?.disconnect() }
        }
    }

    /// `player` : identifiant de l'app qui joue. `listen` : suivre le vrai son.
    func run(_ player: String?, listen: Bool) {
        guard player != self.player || listen != self.listen else { return }
        self.player = player
        self.listen = listen
        disconnect()
        wait = 0
        retries = 0
        guard player != nil else {
            clock.stop()
            bars = [Float](repeating: 0, count: Spectrum.count)
            return
        }
        clock.start(on: screen())
    }

    /// L'écran ou la cadence voulue a changé.
    func retime() {
        guard clock.running else { return }
        clock.stop()
        clock.start(on: screen())
    }

    private func connect() {
        guard #available(macOS 14.2, *), listen, let player = player else { return }
        let made = (tap as? MusicTap) ?? MusicTap()
        tap = made
        made.setStep(soundStep)
        connected = true
        pending = true
        deaf = 0
        attempt += 1
        let mine = attempt
        made.start(prefix: player) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self = self, self.attempt == mine else { return }
                self.pending = false
                if !ok { self.connected = false }
            }
        }
    }

    private func disconnect() {
        if #available(macOS 14.2, *) { (tap as? MusicTap)?.stop() }
        attempt += 1
        connected = false
        pending = false
    }

    var ear: (progress: String, blocks: Int)? {
        guard #available(macOS 14.2, *), let tap = tap as? MusicTap else { return nil }
        return (tap.progress, tap.blocks)
    }

    private func sound() -> (bars: [Float], quiet: TimeInterval)? {
        guard #available(macOS 14.2, *), connected, let tap = tap as? MusicTap else { return nil }
        return tap.read()
    }

    private func tick(_ elapsed: Double) {
        wait -= elapsed
        // Le lecteur n'apparaît côté son qu'une fois qu'il joue : on réessaie toutes les 2 s.
        if !connected && wait <= 0 {
            wait = 2
            connect()
        }
        var target: [Float]
        if let reading = sound(), reading.quiet.isFinite {
            proven = player
            target = reading.bars
            // Une écoute devenue muette se rebranche.
            if reading.quiet > 12 { disconnect() }
        } else {
            target = listen && proven == player
                ? [Float](repeating: 0, count: Spectrum.count)
                : Spectrum.imitation(at: ProcessInfo.processInfo.systemUptime)
            // L'autorisation donnée après le branchement n'est pas toujours prise en
            // compte : au bout de 10 s sans rien, on rebranche, trois fois au plus.
            if connected && !pending {
                deaf += elapsed
                if deaf > 10 && retries < 3 {
                    retries += 1
                    disconnect()
                }
            }
        }
        let gain = Spectrum.gain(volume: volume())
        target = target.map { $0 * gain }
        let next = Spectrum.follow(bars, target, elapsed: elapsed)
        if next != bars { bars = next }
    }
}
