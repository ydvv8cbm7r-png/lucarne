import AppKit
import ApplicationServices
import Combine
import ServiceManagement

/// Les niveaux réglables.
enum LevelKind {
    case volume, brightness, keyboard

    /// Nom annoncé à Lucarne.
    var tag: String {
        switch self {
        case .volume: return "volume"
        case .brightness: return "brightness"
        case .keyboard: return "keyboard"
        }
    }

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Luminosité"
        case .keyboard: return "Clavier"
        }
    }

    /// Symbole système (SF Symbols) qui correspond au niveau.
    func symbol(for level: Double?) -> String {
        let level = level ?? 0.5
        switch self {
        case .volume:
            if level <= 0 { return "speaker.slash.fill" }
            if level < 0.34 { return "speaker.wave.1.fill" }
            if level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness:
            return level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .keyboard:
            return "keyboard"
        }
    }
}

extension LevelKind {
    /// Symboles placés de chaque côté de la barre, dans l'affichage à l'écran.
    var endSymbols: (low: String, high: String) {
        switch self {
        case .volume: return ("speaker.fill", "speaker.wave.3.fill")
        case .brightness: return ("sun.min.fill", "sun.max.fill")
        case .keyboard: return ("light.min", "light.max")
        }
    }

    /// Valeur actuelle sur le Mac, ou nil si elle est illisible.
    func read() -> Float? {
        switch self {
        case .volume: return Volume.get()
        case .brightness: return Brightness.get()
        case .keyboard: return KeyboardLight.get()
        }
    }

    /// Change la valeur sur le Mac. Faux si c'est refusé.
    func write(_ value: Float) -> Bool {
        switch self {
        case .volume: return Volume.set(value)
        case .brightness: return Brightness.set(value)
        case .keyboard: return KeyboardLight.set(value)
        }
    }
}

/// 0.42 devient « 42 % ».
func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }

/// Emplacement de l'affichage à l'écran.
enum HUDPosition: Int { case topRight, top, bottom, side }

/// Onglet affiché dans le panneau.
enum PanelTab: Hashable { case controls, edges, display, general }

extension EdgeAction {
    var name: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Lumière"
        case .keyboard: return "Clavier"
        case .video: return "Vidéo"
        case .track: return "Morceaux"
        case .tabs: return "Onglets"
        case .none: return "Rien"
        }
    }
    var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .keyboard: return "keyboard"
        case .video: return "goforward"
        case .track: return "forward.end.fill"
        case .tabs: return "square.on.square"
        case .none: return "nosign"
        }
    }
    /// Le niveau réglé, pour ce qui en est un.
    var level: LevelKind? {
        switch self {
        case .volume: return .volume
        case .brightness: return .brightness
        case .keyboard: return .keyboard
        case .video, .track, .tabs, .none: return nil
        }
    }
}

extension TrackpadEdge {
    var title: String {
        switch self {
        case .left: return "Bord gauche"
        case .right: return "Bord droit"
        case .top: return "Bord du haut"
        case .bottom: return "Bord du bas"
        }
    }
}

/// Réglages de l'app et niveaux affichés dans le panneau.
/// Chaque réglage est enregistré dès qu'il change.
@MainActor
final class AppModel: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var enabled = true { didSet { defaults.set(!enabled, forKey: "disabled") } }
    /// Ce que règle chaque bord.
    @Published var actions = EdgeAction.usual {
        didSet {
            let saved = actions.map { ($0.key.rawValue, $0.value.rawValue) }
            defaults.set(Dictionary(uniqueKeysWithValues: saved), forKey: "edges")
        }
    }
    /// Le bord choisi dans l'onglet Bords.
    @Published var selectedEdge = TrackpadEdge.right
    /// Un bord au moins fait avancer la vidéo.
    var video: Bool { actions.values.contains(.video) }
    /// Un bord au moins appuie sur des touches : macOS demande l'Accessibilité.
    var needsKeys: Bool { actions.values.contains { [.video, .track, .tabs].contains($0) } }
    /// Variation du niveau pour une course complète du trackpad (1.25 = 125 %).
    @Published var sensitivity = 1.25 { didSet { defaults.set(sensitivity, forKey: "sensitivity") } }
    /// Largeur de la zone de départ, en part de la largeur du trackpad.
    @Published var edgeWidth = 0.05 { didSet { defaults.set(edgeWidth, forKey: "edgeWidth") } }
    /// Icône dans le Dock, comme une app classique.
    @Published var showDock = true { didSet { defaults.set(!showDock, forKey: "noDock"); dockChanged() } }
    /// Nombre de pressions de flèche pour un balayage de toute la largeur.
    @Published var videoSteps = 10.0 { didSet { defaults.set(videoSteps, forKey: "videoBalance") } }
    /// Afficher la position dans la vidéo (YouTube).
    @Published var showPosition = true { didSet { defaults.set(!showPosition, forKey: "noPosition") } }
    @Published var showHUD = true { didSet { defaults.set(!showHUD, forKey: "hideHUD") } }
    /// En plein écran, pas de bulle de son sur la vidéo.
    @Published var quietFullScreen = true {
        didSet { defaults.set(!quietFullScreen, forKey: "noQuietFullScreen") }
    }
    /// Doigt lent : réglage plus fin.
    @Published var fineTouch = true { didSet { defaults.set(!fineTouch, forKey: "noFineTouch") } }
    /// Crans et butées sous le doigt.
    @Published var haptics = true { didSet { defaults.set(!haptics, forKey: "noHaptics") } }
    @Published var hudPosition = HUDPosition.topRight {
        didSet { defaults.set(hudPosition.rawValue, forKey: "hudPosition") }
    }
    /// Lucarne ouverte : les réglages s'affichent dans son encoche, pas dans la bulle.
    @Published var useNotch = true { didSet { defaults.set(!useNotch, forKey: "noNotch") } }
    @Published private(set) var notchRunning = false

    @Published private(set) var volume: Double? = nil
    @Published private(set) var brightness: Double? = nil
    @Published private(set) var keyboard: Double? = nil
    @Published private(set) var openAtLogin = false
    /// Accès Accessibilité accordé (nécessaire pour la vidéo seulement).
    @Published private(set) var canPressKeys = false
    @Published var tab = PanelTab.controls
    @Published var trackpadFound = false

    /// Fourni par l'application.
    var redetect: () -> Void = {}
    var tryHUD: () -> Void = {}
    var dockChanged: () -> Void = {}

    init() {
        enabled = !defaults.bool(forKey: "disabled")
        actions = EdgeAction.restore(defaults.dictionary(forKey: "edges") as? [String: String],
                                     swapped: defaults.bool(forKey: "swapped"),
                                     keyboard: !defaults.bool(forKey: "noKeyboardEdge"),
                                     video: !defaults.bool(forKey: "noVideo"))
        sensitivity = defaults.object(forKey: "sensitivity") as? Double ?? 1.25
        edgeWidth = defaults.object(forKey: "edgeWidth") as? Double ?? 0.05
        showDock = !defaults.bool(forKey: "noDock")
        videoSteps = defaults.object(forKey: "videoBalance") as? Double ?? 10.0
        showPosition = !defaults.bool(forKey: "noPosition")
        showHUD = !defaults.bool(forKey: "hideHUD")
        quietFullScreen = !defaults.bool(forKey: "noQuietFullScreen")
        hudPosition = (defaults.object(forKey: "hudPosition") as? Int)
            .flatMap(HUDPosition.init(rawValue:)) ?? .topRight
        useNotch = !defaults.bool(forKey: "noNotch")
        fineTouch = !defaults.bool(forKey: "noFineTouch")
        haptics = !defaults.bool(forKey: "noHaptics")
    }

    func level(_ kind: LevelKind) -> Double? {
        switch kind {
        case .volume: return volume
        case .brightness: return brightness
        case .keyboard: return keyboard
        }
    }

    /// Met à jour l'affichage, sans toucher au Mac.
    func record(_ kind: LevelKind, _ value: Double?) {
        switch kind {
        case .volume: volume = value
        case .brightness: brightness = value
        case .keyboard: keyboard = value
        }
    }

    /// Change le volume, la luminosité de l'écran ou celle du clavier.
    func setLevel(_ kind: LevelKind, to value: Double) {
        Volume.forget()
        if kind.write(Float(value)) { record(kind, value) }
    }

    /// Relit les valeurs actuelles du Mac.
    func refresh() {
        for kind in [LevelKind.volume, .brightness, .keyboard] {
            record(kind, kind.read().map { Double($0) })
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
        canPressKeys = AXIsProcessTrusted()
        notchRunning = NotchLink.running
    }

    /// Retire la ligne de Rebord, et elle seule, de la liste Accessibilité.
    /// Après une mise à jour, l'ancienne reste cochée mais ne vaut plus.
    /// L'interface n'attend pas : `done` reçoit ensuite le code de tccutil.
    static func forgetAccessibility(then done: @escaping @MainActor @Sendable (Int32) -> Void) {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "local.rebord.app"]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        reset.terminationHandler = { finished in
            let code = finished.terminationStatus
            Task { @MainActor in done(code) }
        }
        do { try reset.run() } catch { done(-1) }
    }

    /// Demande à macOS d'afficher sa fenêtre d'autorisation.
    func askForAccessibility() {
        guard !AXIsProcessTrusted() else { canPressKeys = true; return }
        Self.forgetAccessibility { [weak self] _ in
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            self?.canPressKeys = AXIsProcessTrusted()
        }
    }

    func openAccessibilitySettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    func setOpenAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            _ = NSAlert(error: error).runModal()
        }
        openAtLogin = service.status == .enabled
    }
}
