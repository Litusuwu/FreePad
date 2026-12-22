import Foundation

/// El gesto "Apps" de macOS 26 (pellizco con 4 o 5 dedos) usa el mismo movimiento que FreePad,
/// así que con los dos activos se abren ambas pantallas a la vez.
/// Esto lo desactiva en las preferencias del trackpad del usuario (como hace Ajustes del Sistema)
/// y guarda los valores anteriores para poder devolverlos.
/// No necesita permisos: son preferencias del propio usuario y la app no usa sandbox.
enum SystemPinchGesture {
    /// Trackpad integrado y trackpad Bluetooth (Magic Trackpad)
    private static let trackpadDomains = ["com.apple.AppleMultitouchTrackpad",
                                          "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    private static let trackpadKeys = ["TrackpadFourFingerPinchGesture", "TrackpadFiveFingerPinchGesture"]
    /// Copia en el dominio global del equipo, la que lee Ajustes del Sistema
    private static let hostKeys = ["com.apple.trackpad.fourFingerPinchSwipeGesture",
                                   "com.apple.trackpad.fiveFingerPinchSwipeGesture"]
    /// macOS lo trae activado con valor 2
    private static let systemDefault = 2
    private static let savedKey = "savedSystemPinchGesture"

    /// ¿Está activo el gesto del sistema en algún trackpad?
    static var isEnabled: Bool {
        trackpadDomains.contains { domain in
            trackpadKeys.contains { key in value(key, domain: domain, host: kCFPreferencesAnyHost) != 0 }
        }
    }

    /// ¿Lo desactivó FreePad (y por tanto puede devolverlo)?
    static var wasDisabledByFreePad: Bool {
        UserDefaults.standard.dictionary(forKey: savedKey) != nil
    }

    /// Desactiva el gesto del sistema y recuerda los valores que había.
    static func disable() {
        if !wasDisabledByFreePad {
            var saved: [String: Int] = [:]
            for domain in trackpadDomains {
                for key in trackpadKeys { saved["\(domain)|\(key)"] = value(key, domain: domain, host: kCFPreferencesAnyHost) }
            }
            for key in hostKeys { saved["host|\(key)"] = value(key, domain: kCFPreferencesAnyApplication as String,
                                                               host: kCFPreferencesCurrentHost) }
            UserDefaults.standard.set(saved, forKey: savedKey)
        }
        write { _ in 0 }
        DebugLog.write("system pinch gesture disabled")
    }

    /// Devuelve los valores que había antes de desactivarlo.
    static func restore() {
        guard let saved = UserDefaults.standard.dictionary(forKey: savedKey) as? [String: Int] else { return }
        write { saved[$0] ?? systemDefault }
        UserDefaults.standard.removeObject(forKey: savedKey)
        DebugLog.write("system pinch gesture restored")
    }

    // MARK: - Preferencias

    private static func value(_ key: String, domain: String, host: CFString) -> Int {
        let v = CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, host)
        return (v as? NSNumber)?.intValue ?? systemDefault
    }

    private static func write(_ newValue: (String) -> Int) {
        for domain in trackpadDomains {
            for key in trackpadKeys {
                CFPreferencesSetValue(key as CFString, newValue("\(domain)|\(key)") as CFNumber,
                                      domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            }
            CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        for key in hostKeys {
            CFPreferencesSetValue(key as CFString, newValue("host|\(key)") as CFNumber,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        applyNow()
    }

    /// Hace que el sistema lea los cambios sin cerrar sesión (lo mismo que usa Ajustes del Sistema).
    private static func applyNow() {
        let tool = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
        guard FileManager.default.isExecutableFile(atPath: tool) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-u"]
        try? p.run()
    }
}
