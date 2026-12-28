@preconcurrency import AVFoundation
import AppKit
import SwiftUI

/// La caméra en miroir. Elle ne tourne que pendant qu'on la regarde.
@MainActor
final class CameraMirror: ObservableObject {
    enum State { case off, starting, running, denied, missing, failed }
    @Published private(set) var state = State.off
    /// L'image en cours, neuve à chaque ouverture : reprendre la session d'avant ne
    /// marchait qu'une fois.
    private(set) var picture: AVCaptureVideoPreviewLayer? = nil
    private let queue = DispatchQueue(label: "lucarne.camera")
    private var wanted = false
    /// Numéro de l'ouverture, pour ignorer la réponse d'une ouverture déjà refermée.
    private var attempt = 0
    private var watcher: NSObjectProtocol? = nil
    /// Images dont la caméra n'a pas fini de s'arrêter.
    private var retiring: [AVCaptureVideoPreviewLayer] = []

    func start() {
        wanted = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self = self else { return }
                Task { @MainActor in
                    if !granted { self.state = .denied } else if self.wanted { self.run() }
                }
            }
        default: state = .denied
        }
    }

    /// Après un échec : on recommence de zéro.
    func retry() {
        stop()
        start()
    }

    private func run() {
        guard picture == nil else { return }
        // La caméra du Mac d'abord : un iPhone posé à côté peut se proposer à sa place.
        let builtIn = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices.first
        guard let device = builtIn ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            MirrorLog.note("aucune caméra utilisable")
            state = .missing
            return
        }
        let session = AVCaptureSession()
        guard session.canAddInput(input) else {
            MirrorLog.note("\(device.localizedName) : refusée par la session")
            state = .missing
            return
        }
        session.addInput(input)
        // Tout est réglé avant le démarrage : rien ne doit toucher à la session pendant
        // qu'elle démarre, sur son fil.
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        picture = layer
        state = .starting
        attempt += 1
        let number = attempt
        watcher = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] notice in
            let error = notice.userInfo?[AVCaptureSessionErrorKey] as? NSError
            MirrorLog.note("erreur : \(error.map { "\($0.domain) \($0.code), \($0.localizedDescription)" } ?? "inconnue")")
            MainActor.assumeIsolated { self?.finished(number, running: false) }
        }
        let name = device.localizedName
        queue.async { [weak self] in
            session.startRunning()
            let running = session.isRunning
            MirrorLog.note("\(name) : \(running ? "en marche" : "n'a pas démarré")")
            Task { @MainActor in self?.finished(number, running: running) }
        }
    }

    private func finished(_ number: Int, running: Bool) {
        guard number == attempt, picture != nil else { return }
        state = running ? .running : .failed
    }

    func stop() {
        wanted = false
        attempt += 1
        state = .off
        if let watcher = watcher { NotificationCenter.default.removeObserver(watcher) }
        watcher = nil
        guard let layer = picture, let session = layer.session else { picture = nil; return }
        picture = nil
        // L'image n'est lâchée qu'une fois la caméra arrêtée.
        retiring.append(layer)
        queue.async { [weak self] in
            session.stopRunning()
            MirrorLog.note("arrêtée")
            Task { @MainActor in _ = self?.retiring.removeFirst() }
        }
    }
}

/// Ce qui arrive à la caméra, pour comprendre quand elle refuse de s'allumer.
/// Aucune image n'est gardée.
enum MirrorLog {
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Lucarne-miroir.log")

    static func note(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        text += "\(stamp) \(line)\n"
        // Les deux cents dernières lignes suffisent.
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).suffix(200)
        try? (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// L'image de la caméra, retournée comme dans un miroir.
struct CameraPreview: NSViewRepresentable {
    let picture: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = picture
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
