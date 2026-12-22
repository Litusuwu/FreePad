import AppKit
import ApplicationServices

/// Guarda y restaura la posición y el tamaño de las ventanas de las demás apps.
/// Al mostrar el Dock (desactivando un momento su ocultación automática) macOS achica las
/// ventanas maximizadas o en mosaico; al cerrar FreePad se devuelven a como estaban.
/// Necesita el permiso de Accesibilidad.
enum WindowFrames {
    struct Saved: @unchecked Sendable {
        let window: AXUIElement
        let position: CGPoint
        let size: CGSize
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Pide el permiso (abre el aviso del sistema la primera vez).
    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Ventanas visibles (no minimizadas) de las apps normales. Llamar fuera del hilo principal.
    static func snapshot(pids: [pid_t]) -> [Saved] {
        var result: [Saved] = []
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard let windows = copy(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
            for w in windows {
                if (copy(w, kAXMinimizedAttribute) as? Bool) == true { continue }
                guard let pos = point(w), let size = size(w), size.width > 1, size.height > 1 else { continue }
                result.append(Saved(window: w, position: pos, size: size))
            }
        }
        return result
    }

    /// Devuelve a su sitio las ventanas que hayan cambiado. Llamar fuera del hilo principal.
    static func restore(_ saved: [Saved]) {
        for s in saved {
            guard let pos = point(s.window), let size = size(s.window) else { continue }
            let moved = abs(pos.x - s.position.x) > 1 || abs(pos.y - s.position.y) > 1
            let resized = abs(size.width - s.size.width) > 1 || abs(size.height - s.size.height) > 1
            guard moved || resized else { continue }
            // posición → tamaño → posición: evita que macOS recorte el tamaño contra el borde
            set(s.window, kAXPositionAttribute, s.position)
            set(s.window, kAXSizeAttribute, s.size)
            set(s.window, kAXPositionAttribute, s.position)
        }
    }

    // MARK: AX

    private static func copy(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
    }

    private static func point(_ e: AXUIElement) -> CGPoint? {
        guard let v = copy(e, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    private static func size(_ e: AXUIElement) -> CGSize? {
        guard let v = copy(e, kAXSizeAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }

    private static func set(_ e: AXUIElement, _ attr: String, _ point: CGPoint) {
        var p = point
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(e, attr as CFString, v) }
    }

    private static func set(_ e: AXUIElement, _ attr: String, _ size: CGSize) {
        var s = size
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(e, attr as CFString, v) }
    }
}
