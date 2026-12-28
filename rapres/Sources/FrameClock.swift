import AppKit
import QuartzCore

/// Garde l'écran à sa cadence maximale (120 images par seconde sur ProMotion) pendant un geste :
/// sinon macOS peut le ralentir pour économiser la batterie, juste quand la barre bouge.
/// Sur un écran à 60, il n'y a rien à faire : les animations suivent déjà chaque image.
@MainActor
final class RateHold: NSObject {
    private var link: AnyObject?

    /// Ce que l'écran peut montrer, en images par seconde.
    static func best(_ screen: NSScreen?) -> Int { max(30, screen?.maximumFramesPerSecond ?? 60) }

    /// À rappeler tant que ça bouge : s'arrête `seconds` après le dernier appel.
    func hold(on screen: NSScreen?, for seconds: Double = 0.6) {
        guard #available(macOS 14.0, *), let screen = screen, Self.best(screen) > 60,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        if link == nil {
            let top = Float(Self.best(screen))
            let made = screen.displayLink(target: self, selector: #selector(tick))
            made.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: top, preferred: top)
            made.add(to: .main, forMode: .common)
            link = made
        }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(letGo), object: nil)
        perform(#selector(letGo), with: nil, afterDelay: seconds, inModes: [.common])
    }

    @objc private func tick() {}

    @objc private func letGo() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        link = nil
    }
}

/// Les petits crans sous le doigt.
@MainActor
enum Tick {
    /// Un cran : la vidéo vient de sauter.
    static func step() { play(.levelChange) }
    /// Une butée : 0 ou 100 %.
    static func stop() { play(.alignment) }

    private static func play(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
