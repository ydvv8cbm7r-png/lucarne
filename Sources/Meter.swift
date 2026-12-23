import CoreAudio
import Foundation

/// La hauteur des barres, trente fois par seconde : le son réel quand il est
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
    private var timer: Timer?
    private var tap: AnyObject?
    private var connected = false
    private var ticks = 0
    /// Branchement en cours : macOS peut être en train de demander l'autorisation.
    private var pending = false
    /// Numéro du branchement, pour ignorer la réponse d'un branchement abandonné.
    private var attempt = 0
    /// Images passées depuis le branchement sans rien entendre.
    private var deaf = 0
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
        ticks = 0
        retries = 0
        guard player != nil else {
            timer?.invalidate()
            timer = nil
            bars = [Float](repeating: 0, count: Spectrum.count)
            return
        }
        guard timer == nil else { return }
        let made = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(made, forMode: .common)
        timer = made
    }

    private func connect() {
        guard #available(macOS 14.2, *), listen, let player = player else { return }
        let found = MusicTap.processes(bundlePrefix: player)
        guard !found.isEmpty else { return }
        let made = (tap as? MusicTap) ?? MusicTap()
        tap = made
        connected = true
        pending = true
        deaf = 0
        attempt += 1
        let mine = attempt
        made.start(found) { [weak self] ok in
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

    private func sound() -> (bars: [Float], quiet: TimeInterval)? {
        guard #available(macOS 14.2, *), connected, let tap = tap as? MusicTap else { return nil }
        return tap.read()
    }

    private func tick() {
        ticks += 1
        // Le lecteur n'apparaît côté son qu'une fois qu'il joue : on réessaie toutes les 2 s.
        if !connected && ticks % 60 == 1 { connect() }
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
                deaf += 1
                if deaf > 300 && retries < 3 {
                    retries += 1
                    disconnect()
                }
            }
        }
        let gain = Spectrum.gain(volume: volume())
        target = target.map { $0 * gain }
        let next = Spectrum.follow(bars, target)
        if next != bars { bars = next }
    }
}
