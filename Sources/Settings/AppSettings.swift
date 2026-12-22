import SwiftUI
import Carbon.HIToolbox

enum GlassTint: String, CaseIterable, Identifiable {
    case none, blue, purple, pink, orange, green, graphite
    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return String(localized: "Sin tinte")
        case .blue: return String(localized: "Azul")
        case .purple: return String(localized: "Morado")
        case .pink: return String(localized: "Rosa")
        case .orange: return String(localized: "Naranja")
        case .green: return String(localized: "Verde")
        case .graphite: return String(localized: "Grafito")
        }
    }

    var color: Color? {
        switch self {
        case .none: return nil
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .orange: return .orange
        case .green: return .green
        case .graphite: return .gray
        }
    }
}

/// Ajustes guardados en UserDefaults. Cada cambio se guarda solo.
@MainActor @Observable
final class AppSettings {
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored var onHotKeyChange: (() -> Void)?
    @ObservationIgnored var onPinchChange: (() -> Void)?
    @ObservationIgnored var onGridChange: (() -> Void)?

    var rows: Int { didSet { save("rows", rows); if rows != oldValue { onGridChange?() } } }
    var columns: Int { didSet { save("columns", columns); if columns != oldValue { onGridChange?() } } }
    var clearGlass: Bool { didSet { save("clearGlass", clearGlass) } }
    var tint: GlassTint { didSet { save("tint", tint.rawValue) } }

    var hotKeyCode: Int { didSet { save("hotKeyCode", hotKeyCode); onHotKeyChange?() } }
    var hotKeyModifiers: Int { didSet { save("hotKeyModifiers", hotKeyModifiers); onHotKeyChange?() } }
    var hotKeyDisplay: String { didSet { save("hotKeyDisplay", hotKeyDisplay) } }

    /// true: desenfoque en vivo de lo que hay detrás · false: fondo de pantalla desenfocado
    var liveBackdrop: Bool { didSet { save("liveBackdrop", liveBackdrop) } }
    /// Mostrar el Dock al abrir FreePad aunque se oculte solo (necesita Accesibilidad
    /// para devolver las ventanas a su tamaño al cerrar).
    var showDock: Bool { didSet { save("showDock", showDock); if showDock { WindowFrames.requestPermission() } } }

    /// "system", "en" o "es". Se guarda en AppleLanguages de la app (se aplica al reiniciar).
    var language: String {
        didSet {
            if language == "system" {
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([language], forKey: "AppleLanguages")
            }
            save("language", language)
        }
    }
    /// Idioma con el que arrancó esta ejecución (para saber si hace falta reiniciar).
    @ObservationIgnored let launchLanguage: String

    static func relaunch() {
        let url = Bundle.main.bundleURL
        // Se abre una nueva instancia tras salir de esta
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"$0\"", url.path]
        try? task.run()
        NSApp.terminate(nil)
    }

    var pinchEnabled: Bool {
        didSet {
            save("pinchEnabled", pinchEnabled)
            // Sin el pellizco de FreePad, devolver el gesto "Apps" del sistema si lo habíamos quitado
            if !pinchEnabled, oldValue, SystemPinchGesture.wasDisabledByFreePad { SystemPinchGesture.restore() }
            onPinchChange?()
        }
    }
    /// 0 = poco sensible (hay que cerrar mucho los dedos), 1 = muy sensible
    var pinchSensitivity: Double { didSet { save("pinchSensitivity", pinchSensitivity); onPinchChange?() } }

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "rows": 5,
            "columns": 7,
            "clearGlass": false,
            "tint": GlassTint.none.rawValue,
            "hotKeyCode": kVK_ANSI_L,
            "hotKeyModifiers": Int(NSEvent.ModifierFlags([.command, .option]).rawValue),
            "hotKeyDisplay": "⌥⌘L",
            "pinchEnabled": true,
            "liveBackdrop": true,
            "showDock": true,
            "pinchSensitivity": 0.5,
            "language": "system",
        ])
        rows = d.integer(forKey: "rows")
        columns = d.integer(forKey: "columns")
        clearGlass = d.bool(forKey: "clearGlass")
        tint = GlassTint(rawValue: d.string(forKey: "tint") ?? "") ?? .none
        hotKeyCode = d.integer(forKey: "hotKeyCode")
        hotKeyModifiers = d.integer(forKey: "hotKeyModifiers")
        hotKeyDisplay = d.string(forKey: "hotKeyDisplay") ?? "⌥⌘L"
        pinchEnabled = d.bool(forKey: "pinchEnabled")
        liveBackdrop = d.bool(forKey: "liveBackdrop")
        showDock = d.bool(forKey: "showDock")
        pinchSensitivity = d.double(forKey: "pinchSensitivity")
        let lang = d.string(forKey: "language") ?? "system"
        language = lang
        launchLanguage = lang
    }

    var capacity: Int { rows * columns }

    /// Vidrio elegido en Ajustes (regular/clear + tinte).
    var glass: Glass {
        var g: Glass = clearGlass ? .clear : .regular
        if let c = tint.color { g = g.tint(c.opacity(0.35)) }
        return g
    }

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }
}
