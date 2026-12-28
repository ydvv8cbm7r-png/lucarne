import AppKit
import QuartzCore

/// L'horloge des animations, calée sur l'écran : 60 images par seconde sur un MacBook Air,
/// 120 sur un écran ProMotion. Elle s'arrête d'elle-même quand l'écran s'éteint.
@MainActor
final class FrameClock: NSObject {
    /// Faux : 60 images par seconde au plus, même sur un écran plus rapide.
    static var fullRate = true

    private let step: @MainActor (Double) -> Void
    private var link: CADisplayLink?
    private var last = 0.0
    private weak var place: NSScreen?
    /// Images par seconde au plus, pour ménager la batterie. nil : la vitesse de l'écran.
    var cap: Int? {
        didSet {
            guard cap != oldValue, link != nil else { return }
            let kept = frames
            stop()
            start(on: place)
            frames = kept
        }
    }
    /// Images dessinées depuis le départ, pour l'essai automatique.
    private(set) var frames = 0
    /// La cadence demandée à l'écran.
    private(set) var rate = 0

    /// `step` reçoit le temps écoulé depuis l'image précédente, en secondes.
    init(_ step: @escaping @MainActor (Double) -> Void) { self.step = step }

    var running: Bool { link != nil }

    /// Ce que l'écran peut montrer, en images par seconde.
    static func best(_ screen: NSScreen?) -> Int { max(30, screen?.maximumFramesPerSecond ?? 60) }

    /// Ce qu'on lui demande. En mode économie d'énergie, macOS plafonne à 60 : on fait de même.
    static func wanted(_ screen: NSScreen?) -> Int {
        let calm = !fullRate || ProcessInfo.processInfo.isLowPowerModeEnabled
        return calm ? min(60, best(screen)) : best(screen)
    }

    func start(on screen: NSScreen?) {
        guard link == nil, let screen = screen ?? NSScreen.main else { return }
        place = screen
        rate = min(Self.wanted(screen), cap ?? .max)
        let made = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let top = Float(rate)
        made.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, top), maximum: top, preferred: top)
        made.add(to: .main, forMode: .common)
        last = 0
        frames = 0
        link = made
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        // Après une interruption (écran éteint), on ne rattrape pas le temps perdu.
        let elapsed = last == 0 ? 1 / Double(max(1, rate)) : min(0.15, max(0, now - last))
        last = now
        frames += 1
        step(elapsed)
    }
}

/// Garde l'écran à sa cadence maximale pendant une transition : sinon un écran ProMotion
/// peut ralentir pour économiser la batterie, juste quand la forme bouge.
@MainActor
final class RateHold {
    private let clock = FrameClock { _ in }
    private var release: Task<Void, Never>?

    func hold(on screen: NSScreen?, for seconds: Double = 0.9) {
        guard FrameClock.wanted(screen) > 60 else { return }
        clock.start(on: screen)
        release?.cancel()
        release = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { self?.clock.stop() }
        }
    }
}
