import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

/// Volume de la sortie audio actuelle (API publique d'Apple).
enum Volume {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func output() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    static func get() -> Float? {
        guard let id = output() else { return nil }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                           kAudioDevicePropertyScopeOutput)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static var silenced: Bool?
    /// Fin du glissement : le son a pu être coupé autrement entre-temps.
    static func forget() { silenced = nil }

    static func set(_ newValue: Float) -> Bool {
        guard let id = output() else { return false }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                           kAudioDevicePropertyScopeOutput)
        var value: Float32 = newValue
        let ok = AudioObjectSetPropertyData(
            id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
        // Coupe le son à zéro, le rétablit au-dessus. Sans effet si l'appareil ne le gère pas.
        // Une fois par glissement suffit, puis à chaque passage par zéro.
        let silent = newValue <= 0
        guard silenced != silent else { return ok }
        silenced = silent
        var muteAddr = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var mute: UInt32 = silent ? 1 : 0
        _ = AudioObjectSetPropertyData(
            id, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mute)
        return ok
    }
}

/// Luminosité de l'écran intégré (framework PRIVÉ DisplayServices, chargé à l'exécution).
enum Brightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32

    private static let lib = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let lib = lib, let s = dlsym(lib, name) else { return nil }
        return unsafeBitCast(s, to: type)
    }

    private static func builtInDisplay() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func get() -> Float? {
        guard let id = builtInDisplay(),
              let read = symbol("DisplayServicesGetBrightness", as: Get.self) else { return nil }
        var value: Float = 0
        return read(id, &value) == 0 ? value : nil
    }

    static func set(_ value: Float) -> Bool {
        guard let id = builtInDisplay(),
              let write = symbol("DisplayServicesSetBrightness", as: Set.self) else { return false }
        return write(id, value) == 0
    }
}

/// Rétroéclairage du clavier (framework PRIVÉ CoreBrightness, chargé à l'exécution).
/// La méthode d'écriture avec « fadeSpeed » est celle qui agit sur les puces Apple ;
/// l'ancienne « setBrightness:forKeyboard: » y répond sans rien faire.
enum KeyboardLight {
    private typealias IsBuiltIn = @convention(c) (AnyObject, Selector, UInt64) -> ObjCBool
    private typealias Read = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias Write = @convention(c) (AnyObject, Selector, Float, Int32, ObjCBool, UInt64) -> ObjCBool

    private static let listSelector = NSSelectorFromString("copyKeyboardBacklightIDs")
    private static let builtInSelector = NSSelectorFromString("isKeyboardBuiltIn:")
    private static let readSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let writeSelector =
        NSSelectorFromString("setBrightness:fadeSpeed:commit:forKeyboard:")

    private static let client: NSObject? = {
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
        guard dlopen(path, RTLD_LAZY) != nil,
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return type.init()
    }()

    /// La méthode demandée, si cette version de macOS la propose.
    private static func method<T>(_ selector: Selector, as type: T.Type) -> T? {
        guard let client = client, client.responds(to: selector),
              let implementation = client.method(for: selector) else { return nil }
        return unsafeBitCast(implementation, to: type)
    }

    /// Clavier intégré, ou nil si le Mac n'a pas de clavier éclairé.
    private static let keyboard: UInt64? = {
        guard let client = client, client.responds(to: listSelector),
              let ids = client.perform(listSelector)?.takeRetainedValue() as? [NSNumber] else { return nil }
        let isBuiltIn = method(builtInSelector, as: IsBuiltIn.self)
        let builtIn = ids.first { isBuiltIn?(client, builtInSelector, $0.uint64Value).boolValue == true }
        return (builtIn ?? ids.first)?.uint64Value
    }()

    static func get() -> Float? {
        guard let client = client, let id = keyboard,
              let read = method(readSelector, as: Read.self) else { return nil }
        let value = read(client, readSelector, id)
        return value >= 0 ? min(1, value) : nil
    }

    static func set(_ value: Float) -> Bool {
        guard let client = client, let id = keyboard,
              let write = method(writeSelector, as: Write.self) else { return false }
        return write(client, writeSelector, value, 100, ObjCBool(true), id).boolValue
    }

    /// Pour l'essai automatique : quelles méthodes ce macOS propose-t-il ?
    static func describe() -> String {
        guard let client = client else { return "CoreBrightness indisponible" }
        let selectors = [listSelector, builtInSelector, readSelector, writeSelector]
        return selectors.map { selector -> String in
            let found = class_getInstanceMethod(type(of: client), selector)
            let types = found.flatMap { method_getTypeEncoding($0) }.map { String(cString: $0) }
            return "\(NSStringFromSelector(selector)) \(types ?? "absente")"
        }.joined(separator: " ; ")
    }
}
