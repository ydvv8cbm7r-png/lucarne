@preconcurrency import AVFoundation
import AppKit
import SwiftUI

/// La caméra en miroir. Elle ne tourne que pendant qu'on la regarde.
@MainActor
final class CameraMirror: ObservableObject {
    enum State { case off, running, denied, missing }
    @Published private(set) var state = State.off
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "lucarne.camera")
    private var wanted = false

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

    private func run() {
        if session.inputs.isEmpty {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { state = .missing; return }
            session.addInput(input)
        }
        state = .running
        let session = self.session
        queue.async { session.startRunning() }
    }

    func stop() {
        wanted = false
        guard state == .running else { return }
        state = .off
        let session = self.session
        queue.async { session.stopRunning() }
    }
}

/// L'image de la caméra, retournée comme dans un miroir.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
