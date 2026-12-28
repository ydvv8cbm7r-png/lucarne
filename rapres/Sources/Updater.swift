import Foundation

/// Installe la dernière version publiée sur GitHub : elle la télécharge, la compile sur ce
/// Mac, remplace l'app puis la relance. Le script tourne à part, dans sa propre session,
/// pour continuer quand l'installation ferme l'app.
@MainActor
final class Updater: ObservableObject {
    enum Status: Equatable {
        case idle
        case working(String)
        case upToDate
        case failed(String)
        case installed
    }

    static let repository = "https://github.com/ydvv8cbm7r-png/rebord.git"
    static let published = URL(string: "https://raw.githubusercontent.com/ydvv8cbm7r-png/rebord/main/Info.plist")!
    /// Ce que raconte le script, pour l'app et pour comprendre un échec.
    let log = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Rebord-maj.log")

    @Published private(set) var status = Status.idle
    /// Le numéro de la version publiée, quand elle est plus récente que celle-ci.
    @Published private(set) var available: String? {
        didSet { if available != oldValue { availableChanged(available) } }
    }
    var availableChanged: (String?) -> Void = { _ in }
    /// Regarder de temps en temps si une nouvelle version est publiée.
    @Published var notifies = !UserDefaults.standard.bool(forKey: "noUpdateNotice") {
        didSet {
            UserDefaults.standard.set(!notifies, forKey: "noUpdateNotice")
            if notifies { lookSoon(after: 0) } else { available = nil }
        }
    }
    private var rounds: Timer?
    private var looked = Date.distantPast
    var busy: Bool { if case .working = status { return true }; return false }

    private var watch: Timer?
    private var script: pid_t = 0
    private var started = Date()

    init() {
        // La version précédente vient de s'installer : on le dit à la nouvelle.
        let when = UserDefaults.standard.double(forKey: "justUpdated")
        if when > 0 {
            UserDefaults.standard.removeObject(forKey: "justUpdated")
            if Date().timeIntervalSince1970 - when < 300 { status = .installed }
        }
    }

    nonisolated static let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    /// Un premier regard peu après l'ouverture, puis toutes les trois heures.
    func watchReleases() {
        lookSoon(after: 0)
        let timer = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookSoon(after: 3 * 3600) }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        rounds = timer
    }

    /// Regarde, sauf si on l'a déjà fait il y a moins de `delay` secondes.
    func lookSoon(after delay: TimeInterval) {
        guard rounds != nil || delay == 0, notifies, !busy, Date().timeIntervalSince(looked) >= delay else { return }
        Task { await look() }
    }

    /// Lit le numéro de la version publiée. Sans réseau, rien ne change : on réessaiera.
    func look(installed: String = Updater.installed) async {
        let before = looked
        looked = Date()
        var request = URLRequest(url: Self.published, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Rebord", forHTTPHeaderField: "User-Agent")
        guard let (data, answer) = try? await URLSession.shared.data(for: request),
              (answer as? HTTPURLResponse)?.statusCode == 200,
              let version = Release.version(inPlist: data) else { looked = before; return }
        guard notifies else { return }     // coupé entre-temps
        available = Release.isNewer(version, than: installed) ? version : nil
    }

    /// Le commit dont cette app a été compilée ; vide après une installation depuis un ZIP.
    private var commit: String {
        guard let url = Bundle.main.url(forResource: "commit", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func start() {
        guard !busy else { return }
        guard let bundled = Bundle.main.url(forResource: "maj", withExtension: "sh") else {
            status = .failed("Il manque le script de mise à jour dans l'app.")
            return
        }
        // Le script est copié hors de l'app : elle va être remplacée.
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("rebord-maj-\(ProcessInfo.processInfo.processIdentifier).sh")
        do {
            try FileManager.default.createDirectory(at: log.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: bundled, to: copy)
            script = try Self.detach(["/bin/bash", copy.path, Self.repository, commit], log: log)
        } catch {
            status = .failed(error.localizedDescription)
            return
        }
        started = Date()
        status = .working("Recherche de la dernière version…")
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func read() {
        var code: Int32 = 0
        let ended = waitpid(script, &code, WNOHANG) != 0
        let step = (try? String(contentsOf: log, encoding: .utf8)).flatMap(UpdateLog.read)
        switch step {
        case .working(let text)?:
            if ended {
                finish(.failed("La mise à jour s'est arrêtée."))
            } else if Date().timeIntervalSince(started) > 900 {
                finish(.failed("La mise à jour ne répond plus."))
            } else if status != .working(text) {
                status = .working(text)
            }
        case .upToDate?: finish(.upToDate)
        case .failed(let why)?: finish(.failed(why))
        case .none: if ended { finish(.failed("La mise à jour n'a pas démarré.")) }
        }
    }

    private func finish(_ result: Status) {
        watch?.invalidate()
        watch = nil
        status = result
        if result == .upToDate { available = nil }
    }

    /// Lance un programme dans sa propre session : fermer l'app ne l'interrompt pas.
    static func detach(_ arguments: [String], log: URL) throws -> pid_t {
        var files: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&files)
        defer { posix_spawn_file_actions_destroy(&files) }
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&files, 1, log.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_adddup2(&files, 1, 2)
        var attributes: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))

        let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        // Sans les réglages d'essai de l'app, qui ne doivent pas passer à la suivante.
        let environment: [UnsafeMutablePointer<CChar>?] = ProcessInfo.processInfo.environment
            .filter { !$0.key.hasPrefix("REBORD_") }
            .map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + environment).forEach { free($0) } }
        var pid = pid_t()
        let code = posix_spawn(&pid, arguments[0], &files, &attributes, argv, environment)
        guard code == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        return pid
    }
}

/// Ce que dit le journal du script de mise à jour (`maj.sh`).
enum UpdateLog {
    enum Step: Equatable { case working(String), upToDate, failed(String) }

    static func read(_ text: String) -> Step? {
        var step: Step?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("ETAPE ") { step = .working(String(line.dropFirst(6))) }
            else if line == "AJOUR" { step = .upToDate }
            else if line.hasPrefix("ECHEC ") { return .failed(String(line.dropFirst(6))) }
        }
        return step
    }
}
