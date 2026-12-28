import Foundation

/// Lit les doigts posés sur le trackpad intégré, via MultitouchSupport.
/// C'est un framework PRIVÉ d'Apple : une mise à jour de macOS peut le casser.
/// Il est chargé à l'exécution, donc s'il change l'app l'indique au lieu de planter.
final class Trackpad {
    private typealias Device = UnsafeMutableRawPointer
    private typealias FrameCallback = @convention(c)
        (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias SetCallback = @convention(c) (UnsafeMutableRawPointer, FrameCallback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias IsBuiltIn = @convention(c) (UnsafeMutableRawPointer) -> Bool

    /// Appelé sur le thread principal, seulement pour ce qui regarde l'app.
    static var onNews: ((TouchNews) -> Void)?
    /// Le tri, partagé avec le fil du trackpad.
    private static var gate = TouchGate()
    private static let lock = NSLock()

    /// Les réglages dont dépend le tri.
    static func tune(_ change: (inout TouchGate) -> Void) {
        lock.lock()
        change(&gate)
        lock.unlock()
    }

    private static func read(_ finger: Finger?, _ count: Int) {
        lock.lock()
        let news = gate.read(finger, count: count)
        lock.unlock()
        guard let news = news else { return }
        DispatchQueue.main.async { onNews?(news) }
    }

    private let lib = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private var list: CFArray? // garde les appareils en mémoire
    private var devices: [Device] = []

    private func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let lib = lib, let s = dlsym(lib, name) else { return nil }
        return unsafeBitCast(s, to: type)
    }

    // Disposition d'un doigt en mémoire (96 octets), connue par rétro-ingénierie.
    private static let callback: FrameCallback = { _, data, count, _, _ in
        var first: Finger?, down = 0
        if let data = data {
            for i in 0..<max(0, Int(count)) {
                let p = data + i * 96
                let state = p.load(fromByteOffset: 20, as: Int32.self)
                guard state == 3 || state == 4 else { continue } // 3 = se pose, 4 = posé
                down += 1
                if first == nil {
                    first = Finger(
                        id: p.load(fromByteOffset: 16, as: Int32.self),
                        x: p.load(fromByteOffset: 32, as: Float.self),
                        y: p.load(fromByteOffset: 36, as: Float.self))
                }
            }
        }
        Trackpad.read(first, down)
        return 0
    }

    /// Essai : un doigt qui ne s'arrête pas, 125 mesures par seconde (les Mac de test n'ont pas de trackpad).
    /// `place` donne sa position à chaque instant ; à la fin, il se lève.
    static func rehearse(for seconds: Double, _ place: @escaping (Double) -> (x: Float, y: Float)) {
        Thread.detachNewThread {
            let block = UnsafeMutableRawPointer.allocate(byteCount: 96, alignment: 16)
            defer { block.deallocate() }
            block.initializeMemory(as: UInt8.self, repeating: 0, count: 96)
            block.storeBytes(of: 1, toByteOffset: 16, as: Int32.self)
            block.storeBytes(of: 4, toByteOffset: 20, as: Int32.self)
            let start = ProcessInfo.processInfo.systemUptime
            var time = 0.0
            while time < seconds {
                let spot = place(time)
                block.storeBytes(of: spot.x, toByteOffset: 32, as: Float.self)
                block.storeBytes(of: spot.y, toByteOffset: 36, as: Float.self)
                _ = callback(nil, block, 1, time, 0)
                usleep(8000)
                time = ProcessInfo.processInfo.systemUptime - start
            }
            _ = callback(nil, nil, 0, time, 0)
        }
    }

    /// Renvoie false si aucun trackpad intégré n'est utilisable.
    func start() -> Bool {
        stop()
        guard let create = symbol("MTDeviceCreateList", as: CreateList.self),
              let register = symbol("MTRegisterContactFrameCallback", as: SetCallback.self),
              let startDevice = symbol("MTDeviceStart", as: Start.self),
              let isBuiltIn = symbol("MTDeviceIsBuiltIn", as: IsBuiltIn.self),
              let found = create()?.takeRetainedValue() else { return false }
        list = found
        for i in 0..<CFArrayGetCount(found) {
            guard let raw = CFArrayGetValueAtIndex(found, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            guard isBuiltIn(device) else { continue }
            register(device, Trackpad.callback)
            if startDevice(device, 0) == 0 { devices.append(device) }
        }
        return !devices.isEmpty
    }

    func stop() {
        let unregister = symbol("MTUnregisterContactFrameCallback", as: SetCallback.self)
        let stopDevice = symbol("MTDeviceStop", as: Stop.self)
        for device in devices {
            unregister?(device, Trackpad.callback)
            _ = stopDevice?(device)
        }
        devices = []
        list = nil
    }
}
