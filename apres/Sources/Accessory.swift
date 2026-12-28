import Foundation
import IOKit.ps

/// La batterie d'un casque connecté. Lucarne n'écoute pas le Bluetooth : elle demande à macOS le chiffre
/// qu'il affiche déjà dans son propre menu.
enum AccessoryReader {
    private typealias CopyByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    /// La fonction de macOS qui liste les batteries des accessoires. Elle n'est pas dans les en-têtes publics :
    /// on la cherche à l'exécution, et on s'en passe si elle n'est plus là.
    private static let copyByType: CopyByType? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        return dlsym(everywhere, "IOPSCopyPowerSourcesByType").map { unsafeBitCast($0, to: CopyByType.self) }
    }()

    static var hasQuickWay: Bool { copyByType != nil }

    /// Tout de suite, sans rien lancer.
    static func quick(_ name: String) -> AccessoryCharge? {
        guard let blob = copyByType?(4)?.takeRetainedValue(),      // 4 : les accessoires
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() else { return nil }
        let facts = (sources as [AnyObject]).compactMap {
            IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]
        }
        return AccessoryCharge.read(power: facts, named: name)
    }

    /// Le rapport Bluetooth de macOS : plus complet, mais il prend un instant.
    static func thorough(_ name: String) async -> AccessoryCharge? {
        guard let report = await profile() else { return nil }
        return AccessoryCharge.read(profile: report, named: name)
    }

    static func profile() async -> Data? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let tool = Process(), pipe = Pipe()
                tool.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
                tool.arguments = ["SPBluetoothDataType", "-json"]
                tool.standardOutput = pipe
                tool.standardError = FileHandle.nullDevice
                guard (try? tool.run()) != nil else { done.resume(returning: nil); return }
                let limit = DispatchWorkItem { if tool.isRunning { tool.terminate() } }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8, execute: limit)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                tool.waitUntilExit()
                limit.cancel()
                done.resume(returning: tool.terminationStatus == 0 ? data : nil)
            }
        }
    }
}
