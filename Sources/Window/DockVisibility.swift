import AppKit

/// Espacio que ocupa el Dock en cada borde de la pantalla.
struct DockInsets: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0
    static let zero = DockInsets()
}

/// Mostrar el Dock mientras FreePad está abierto, como el original.
///
/// Una app no puede mostrar el Dock oculto sin cambiar su ajuste (el original podía porque
/// era parte del Dock). Se desactiva la ocultación automática con CoreDockSetAutoHideEnabled
/// y se restaura al cerrar. Como eso cambia el área útil y macOS achica las ventanas
/// maximizadas, antes se guardan sus marcos y al cerrar se devuelven (WindowFrames).
/// Si la app terminara de golpe con el Dock forzado, se restaura en el siguiente arranque.
@MainActor
enum DockVisibility {
    private typealias SetFn = @convention(c) (Bool) -> Void
    private typealias GetFn = @convention(c) () -> Bool
    private static let restoreKey = "restoreDockAutohide"

    private static let api: (get: GetFn, set: SetFn)? = {
        guard let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW),
              let g = dlsym(h, "CoreDockGetAutoHideEnabled"), let s = dlsym(h, "CoreDockSetAutoHideEnabled")
        else { return nil }
        return (unsafeBitCast(g, to: GetFn.self), unsafeBitCast(s, to: SetFn.self))
    }()

    static var isForced: Bool { UserDefaults.standard.bool(forKey: restoreKey) }

    /// ¿El Dock está en ocultación automática (y no lo hemos forzado nosotros)?
    static var isAutoHidden: Bool { !isForced && (api?.get() ?? false) }

    static func forceVisible() {
        guard let api, !isForced, api.get() else { return }
        UserDefaults.standard.set(true, forKey: restoreKey)
        api.set(false)
    }

    private typealias RectFn = @convention(c) (UnsafeMutablePointer<CGRect>) -> Void

    private static let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
    private static let getRect: RectFn? = dlsym(handle, "CoreDockGetRect").map { unsafeBitCast($0, to: RectFn.self) }

    /// Rectángulo real del Dock según el propio Dock, en coordenadas globales con origen
    /// arriba a la izquierda. Si está oculto, su grosor es 0 (pero el largo sigue siendo real).
    static func dockRect() -> CGRect? {
        guard let getRect else { return nil }
        var r = CGRect.zero
        getRect(&r)
        return r.width > 0 || r.height > 0 ? r : nil
    }

    /// El rectángulo del Dock en coordenadas locales de una pantalla (origen arriba a la izquierda).
    static func localDockRect(on screen: NSScreen) -> CGRect? {
        guard let r = dockRect(), let primary = NSScreen.screens.first else { return nil }
        let origin = CGPoint(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY)
        let local = r.offsetBy(dx: -origin.x, dy: -origin.y)
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        return local.intersects(bounds.insetBy(dx: -1, dy: -1)) ? local : nil
    }

    // MARK: apps fijadas en el Dock
    //
    // CoreDockAddFileToDock responde "correcto" pero no añade nada (espera un formato interno
    // sin documentar). Se usa el método de dockutil: editar `persistent-apps` del Dock y
    // reiniciar el Dock (tarda ~1 s; es lo único fiable).

    private static let dockDomain = "com.apple.dock" as CFString
    private static let appsKey = "persistent-apps" as CFString

    private static func persistentApps() -> [[String: Any]] {
        CFPreferencesAppSynchronize(dockDomain)
        return CFPreferencesCopyAppValue(appsKey, dockDomain) as? [[String: Any]] ?? []
    }

    private static func bundleID(of tile: [String: Any]) -> String? {
        (tile["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }

    /// ¿La app ya está fijada en el Dock?
    static func isInDock(bundleID id: String) -> Bool {
        persistentApps().contains { bundleID(of: $0) == id }
    }

    /// Fija la app al final de las apps del Dock.
    static func addToDock(_ app: AppEntry) {
        whenDockIsSettled { addNow(app) }
    }

    /// Quita la app de las apps fijadas del Dock (si está abierta, sigue mientras esté abierta).
    static func removeFromDock(bundleID id: String) {
        whenDockIsSettled { removeNow(bundleID: id) }
    }

    private static func addNow(_ app: AppEntry) {
        var apps = persistentApps()
        guard !apps.contains(where: { bundleID(of: $0) == app.id }) else { return }
        let tile: [String: Any] = [
            "tile-type": "file-tile",
            "tile-data": [
                "bundle-identifier": app.id,
                "file-label": app.name,
                "file-data": ["_CFURLString": app.url.absoluteString, "_CFURLStringType": 15],
            ] as [String: Any],
        ]
        apps.append(tile)
        save(apps)
    }

    private static func removeNow(bundleID id: String) {
        let apps = persistentApps()
        let kept = apps.filter { bundleID(of: $0) != id }
        guard kept.count != apps.count else { return }
        save(kept)
    }

    /// Recién reiniciado, el Dock vuelve a guardar su configuración y pisaría un cambio
    /// nuestro: se espera a que termine de arrancar.
    private static var lastRestart = Date.distantPast

    private static func whenDockIsSettled(_ change: @escaping @MainActor () -> Void) {
        let wait = max(0, 4 - Date().timeIntervalSince(lastRestart))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            MainActor.assumeIsolated { change() }
        }
    }

    private static func save(_ apps: [[String: Any]]) {
        lastRestart = Date()
        CFPreferencesSetAppValue(appsKey, apps as CFArray, dockDomain)
        CFPreferencesAppSynchronize(dockDomain)
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["Dock"]
        try? killall.run()
    }

    static func restore() {
        guard isForced else { return }
        UserDefaults.standard.removeObject(forKey: restoreKey)
        api?.set(true)
    }

    /// Espacio del Dock en la pantalla. Si macOS ya lo descuenta de visibleFrame se usa ese
    /// valor real; si se oculta solo, se estima con el tamaño de icono y se reserva igual,
    /// para que al aparecer (puntero en el borde) no tape la cuadrícula ni los puntos.
    static func insets(for screen: NSScreen) -> DockInsets {
        let prefs = UserDefaults(suiteName: "com.apple.dock")
        let orientation = prefs?.string(forKey: "orientation") ?? "bottom"
        let tile = CGFloat((prefs?.object(forKey: "tilesize") as? NSNumber)?.doubleValue ?? 64)
        let estimate = tile + 20
        let f = screen.frame, v = screen.visibleFrame
        var d = DockInsets()
        switch orientation {
        case "left":
            let real = v.minX - f.minX
            d.left = real > 8 ? real : estimate
        case "right":
            let real = f.maxX - v.maxX
            d.right = real > 8 ? real : estimate
        default:
            let real = v.minY - f.minY
            d.bottom = real > 8 ? real : estimate
        }
        return d
    }
}
