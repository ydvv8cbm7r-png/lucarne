import AppKit
import ApplicationServices

/// Lit la barre de lecture de YouTube dans le navigateur au premier plan,
/// grâce à l'autorisation Accessibilité déjà nécessaire pour les flèches.
/// Rien n'est enregistré ni envoyé.
final class VideoReader {
    private static let chromium: Set<String> = [
        "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]
    private static let others: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox"]

    private let queue = DispatchQueue(label: "local.rebord.video")
    private var bar: AXUIElement?          // barre de lecture déjà trouvée
    private var barPage = ""               // application et titre de fenêtre
    private var retryAfter = Date.distantPast

    /// Rend la position, ou nil si elle est illisible. `completion` est appelée sur le fil principal.
    func read(completion: @escaping (VideoPosition?) -> Void) {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              Self.chromium.contains(id) || Self.others.contains(id) else {
            completion(nil)
            return
        }
        let pid = app.processIdentifier
        let isChromium = Self.chromium.contains(id)
        queue.async {
            let found = self.position(pid: pid, isChromium: isChromium)
            DispatchQueue.main.async { completion(found) }
        }
    }

    private func position(pid: pid_t, isChromium: Bool) -> VideoPosition? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        let focused = asElement(attribute(app, "AXFocusedWindow"))
        // Autre application, onglet ou vidéo : il faut chercher à nouveau.
        let page = "\(pid) \(focused.flatMap { attribute($0, "AXTitle") as? String } ?? "")"
        if page != barPage {
            barPage = page
            bar = nil
            retryAfter = .distantPast
        }
        if let bar = bar, let found = values(of: bar) { return found }
        bar = nil
        guard Date() >= retryAfter else { return nil }

        var windows = list(app, "AXWindows")
        if let focused = focused { windows.insert(focused, at: 0) }
        // La page n'est parcourue que si une fenêtre affiche YouTube.
        guard windows.contains(where: { (attribute($0, "AXTitle") as? String)?.contains("YouTube") == true })
        else { return nil }

        bar = findBar(in: windows)
        if bar == nil && isChromium {
            // Chrome ne décrit le contenu des pages que si on le lui demande.
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            Thread.sleep(forTimeInterval: 0.5)
            bar = findBar(in: windows)
        }
        if bar == nil { retryAfter = Date().addingTimeInterval(5) }
        return bar.flatMap { values(of: $0) }
    }

    private func findBar(in windows: [AXUIElement]) -> AXUIElement? {
        var stack = Array(windows.reversed())
        var visited = 0
        let deadline = Date().addingTimeInterval(1.5)
        while visited < 6000, Date() < deadline, let item = stack.popLast() {
            visited += 1
            if let classes = attribute(item, "AXDOMClassList") as? [String],
               classes.contains("ytp-progress-bar") {
                return item
            }
            stack.append(contentsOf: list(item, "AXChildren").reversed())
        }
        return nil
    }

    private func values(of bar: AXUIElement) -> VideoPosition? {
        if let current = number(bar, "AXValue"), let duration = number(bar, "AXMaxValue"), duration > 1 {
            return VideoPosition(current: current, duration: duration)
        }
        let text = attribute(bar, "AXValueDescription") as? String
            ?? attribute(bar, "AXValue") as? String
        return text.flatMap { videoTimes(in: $0) }
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func list(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        attribute(element, name) as? [AXUIElement] ?? []
    }

    private func number(_ element: AXUIElement, _ name: String) -> Double? {
        (attribute(element, name) as? NSNumber)?.doubleValue
    }

    private func asElement(_ value: AnyObject?) -> AXUIElement? {
        guard let value = value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
