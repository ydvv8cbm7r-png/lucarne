import Foundation
import IOKit.ps

/// Suit la batterie et le branchement du chargeur.
@MainActor
final class BatteryWatcher {
    var changed: (BatteryState) -> Void = { _ in }

    static func read() -> BatteryState? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() else { return nil }
        for source in sources as [AnyObject] {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Int,
                  let full = info[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return BatteryState(percent: current * 100 / full,
                                charging: info[kIOPSIsChargingKey] as? Bool ?? false,
                                plugged: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context = context else { return }
            let watcher = Unmanaged<BatteryWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.report() }
        }, context)?.takeRetainedValue()
        if let source = source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        report()
    }

    private func report() {
        if let state = Self.read() { changed(state) }
    }
}
