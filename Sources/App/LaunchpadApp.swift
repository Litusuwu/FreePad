import AppKit
import SwiftUI
import Carbon

@main
enum LaunchpadMain {
    static func main() {
        LegacyMigration.run()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings!
    private var model: LaunchpadModel!
    private var overlay: OverlayController!
    private let catalog = AppCatalog()
    private let hotKey = HotKey()
    private var settingsWindow: NSWindow?
    private var appearanceObservation: NSKeyValueObservation?
    private var launchedAsLoginItem = false

    private var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // ¿Nos abrió el inicio de sesión? Entonces arrancamos ocultos.
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            launchedAsLoginItem = true
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // .accessory: el Dock no muestra el punto de "abierta". El icono que fijes en el Dock
        // sigue abriendo/cerrando FreePad (llega como "reopen" a applicationShouldHandleReopen).
        NSApp.setActivationPolicy(.accessory)
        guard !isRunningTests else { return }
        DockVisibility.restore()   // por si la última vez se cerró con el Dock forzado

        buildMenu()

        settings = AppSettings()
        model = LaunchpadModel(settings: settings)
        if settings.showDock, !WindowFrames.isTrusted {
            WindowFrames.requestPermission()   // aviso del sistema, con FreePad aún cerrado
        }
        overlay = OverlayController(model: model)

        model.onShowSettings = { [weak self] in self?.showSettings() }
        model.onQuit = { NSApp.terminate(nil) }
        model.onDelete = { [weak self] app in self?.delete(app) }

        settings.onHotKeyChange = { [weak self] in self?.applyHotKey() }
        settings.onPinchChange = { [weak self] in self?.applyPinch() }
        settings.onGridChange = { [weak self] in self?.model.gridDidChange() }

        hotKey.action = { [weak self] in DebugLog.write("hotkey"); self?.overlay.toggle() }
        applyHotKey()

        PinchDetector.shared.onGesture = { [weak self] gesture in
            guard let self else { return }
            switch gesture {
            case .pinchIn: if !self.overlay.isVisible { self.overlay.show() }
            case .spreadOut: if self.overlay.isVisible { self.overlay.dismiss() }
            }
        }
        applyPinch()

        // Iconos claros/oscuros/tintados: se vuelven a generar si cambia la apariencia
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.model.reloadIcons()
                    self?.overlay.appearanceChanged()
                }
            }
        }

        // Primer escaneo fuera del hilo principal, luego vigilar cambios
        let showWhenReady = !launchedAsLoginItem
        catalog.onChange = { [weak self] apps in self?.model.updateApps(apps) }
        Task.detached(priority: .userInitiated) { [catalog] in
            let apps = AppCatalog.scan()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.model.updateApps(apps)
                catalog.startWatching()
                // El aviso del gesto va antes de mostrar FreePad (si no, quedaría tapado)
                self.offerToDisableSystemPinchIfNeeded()
                if showWhenReady { self.overlay.show() }
            }
        }
    }

    /// Clic en el icono del Dock (o abrir la app otra vez): abre o cierra, como el Launchpad original.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard overlay != nil else { return false }
        DebugLog.write("reopen (visible=\(overlay.isVisible), active=\(NSApp.isActive))")
        overlay.toggle()
        return false
    }

    func applicationDidResignActive(_ notification: Notification) {
        DebugLog.write("resignActive")
        overlay?.appDidResignActive()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DockVisibility.restore()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: gesto del sistema

    /// Primer arranque: el gesto "Apps" de macOS usa el mismo pellizco que FreePad.
    /// Se pregunta una sola vez; después se puede cambiar en Ajustes.
    private func offerToDisableSystemPinchIfNeeded() {
        let askedKey = "systemPinchAsked"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: askedKey), settings.pinchEnabled,
              PinchDetector.shared.isAvailable, SystemPinchGesture.isEnabled else { return }
        defaults.set(true, forKey: askedKey)
        let alert = NSAlert()
        alert.messageText = String(localized: "¿Desactivar el gesto “Apps” de macOS?")
        alert.informativeText = String(localized: "FreePad se abre pellizcando con 4 o 5 dedos, el mismo gesto que abre “Apps” en macOS. Si los dos están activos, se abren a la vez. Puedes volver a activarlo en los Ajustes de FreePad.")
        alert.addButton(withTitle: String(localized: "Desactivar gesto del sistema"))
        alert.addButton(withTitle: String(localized: "Ahora no"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { SystemPinchGesture.disable() }
    }

    // MARK: ajustes

    private func applyHotKey() {
        hotKey.register(keyCode: settings.hotKeyCode, modifiers: settings.hotKeyModifiers)
    }

    private func applyPinch() {
        let detector = PinchDetector.shared
        detector.setSensitivity(settings.pinchSensitivity)
        if settings.pinchEnabled { detector.startListening() } else { detector.stopListening() }
    }

    @objc func showSettings() {
        if overlay?.isVisible == true { overlay.dismiss() }
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, pinchAvailable: PinchDetector.shared.isAvailable) { [weak self] in
                self?.model.resetLayout()
            }
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = String(localized: "Ajustes de FreePad")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func delete(_ app: AppEntry) {
        AppRemover.confirmAndRemove(app, in: NSApp.windows.first { $0 is OverlayPanel }) { [weak self] removed in
            if removed { self?.catalog.scheduleRescan(delay: 0.3) }
        }
    }

    // MARK: menú

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "FreePad")
        appMenu.addItem(withTitle: String(localized: "Acerca de FreePad"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: String(localized: "Ajustes…"), action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Ocultar FreePad"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: String(localized: "Salir de FreePad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        // Edición: hace falta para copiar/pegar en los campos de texto (renombrar carpetas)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: String(localized: "Edición"))
        editMenu.addItem(withTitle: String(localized: "Deshacer"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: String(localized: "Rehacer"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cortar"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copiar"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Pegar"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Seleccionar todo"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }
}

/// Icono del Dock: el mismo que la app "Apps" del sistema. Se pide a NSWorkspace para que
/// salga con el estilo actual (claro, oscuro, tintado...). Si no existe, se dibuja uno.
enum AppIcon {
    static let appsPath = "/System/Applications/Apps.app"

    static func current() -> NSImage {
        if FileManager.default.fileExists(atPath: appsPath) {
            return NSWorkspace.shared.icon(forFile: appsPath)
        }
        return make()
    }

    static func make() -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            let inset = rect.insetBy(dx: 50, dy: 50)
            let base = NSBezierPath(roundedRect: inset, xRadius: 92, yRadius: 92)
            NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
                                NSColor(calibratedRed: 0.62, green: 0.30, blue: 0.92, alpha: 1)])?
                .draw(in: base, angle: -60)
            NSColor.white.withAlphaComponent(0.25).setStroke()
            base.lineWidth = 3
            base.stroke()

            let cell: CGFloat = 78, gap: CGFloat = 30
            let total = cell * 3 + gap * 2
            let origin = CGPoint(x: inset.midX - total / 2, y: inset.midY - total / 2)
            let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal,
                                     .systemBlue, .systemIndigo, .systemPink, .white]
            for row in 0 ..< 3 {
                for col in 0 ..< 3 {
                    let r = CGRect(x: origin.x + CGFloat(col) * (cell + gap),
                                   y: origin.y + CGFloat(row) * (cell + gap), width: cell, height: cell)
                    colors[row * 3 + col].withAlphaComponent(0.92).setFill()
                    NSBezierPath(roundedRect: r, xRadius: 20, yRadius: 20).fill()
                }
            }
            return true
        }
    }
}
