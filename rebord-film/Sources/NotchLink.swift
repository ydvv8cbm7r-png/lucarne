import AppKit

/// L'encoche de Lucarne : quand elle peut les montrer, les réglages y vont
/// au lieu de s'afficher dans la bulle de Rebord.
@MainActor
enum NotchLink {
    static let lucarne = "local.lucarne.app"
    private static var last = (value: false, at: -10.0)
    private static var sent = (key: "", at: -10.0)

    static var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: lucarne).isEmpty
    }

    /// Lucarne tourne et dit qu'elle affichera (pas fermée par ses réglages, ni ouverte,
    /// ni en plein écran). Réponse gardée un instant : un glissement demande souvent.
    static func ready() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now - last.at < 0.4 { return last.value }
        var value = false
        if running {
            CFPreferencesAppSynchronize(lucarne as CFString)
            value = CFPreferencesCopyAppValue("showsRebord" as CFString, lucarne as CFString) as? Bool == true
        }
        last = (value, now)
        return value
    }

    /// Envoie à l'encoche. Faux pour ce qu'elle ne sait pas montrer : la bulle s'en charge.
    static func send(_ content: HUDContent) -> Bool {
        switch content {
        case let .level(kind, value?):
            post("local.rebord.level", ["kind": kind.tag, "value": value],
                 key: "\(kind.tag) \(percent(value))")
        case let .video(jumps, position):
            var info: [String: Any] = ["jumps": jumps]
            var key = "video \(jumps)"
            if let position = position {
                info["current"] = position.current
                info["duration"] = position.duration
                key += " \(clock(position.current))"
            }
            post("local.rebord.video", info, key: key)
        default:
            return false
        }
        return true
    }

    private static func post(_ name: String, _ info: [String: Any], key: String) {
        // Pendant un glissement, la même valeur revient sans cesse : une fois suffit,
        // rappelée de temps en temps pour que l'encoche la garde affichée.
        let now = ProcessInfo.processInfo.systemUptime
        if key == sent.key && now - sent.at < 0.4 { return }
        sent = (key, now)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(name), object: nil, userInfo: info, deliverImmediately: true)
    }
}
