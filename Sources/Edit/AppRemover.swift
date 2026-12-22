import AppKit

/// Borrar apps desde FreePad (la ✕ del modo edición o el menú contextual).
/// Todo va a la Papelera con NSWorkspace.recycle: se puede recuperar, y si la app
/// es de otro usuario o de root, macOS pide la contraseña.
/// Las alertas se muestran como hoja de la ventana de FreePad para que queden encima.
@MainActor
enum AppRemover {
    static func confirmAndRemove(_ app: AppEntry, in window: NSWindow?, completion: @escaping (Bool) -> Void) {
        guard app.isRemovable else { completion(false); return }

        if !NSRunningApplication.runningApplications(withBundleIdentifier: app.id).isEmpty {
            let alert = NSAlert()
            alert.messageText = String(localized: "\(app.name) está abierta")
            alert.informativeText = String(localized: "Ciérrala antes de trasladarla a la Papelera.")
            alert.addButton(withTitle: String(localized: "Aceptar"))
            present(alert, in: window) { _ in completion(false) }
            return
        }

        let leftovers = dataFolders(for: app)
        let alert = NSAlert()
        alert.messageText = String(localized: "¿Trasladar “\(app.name)” a la Papelera?")
        alert.informativeText = app.isAppStore
            ? String(localized: "Podrás volver a descargarla desde el App Store.")
            : String(localized: "Podrás recuperarla desde la Papelera mientras no la vacíes.")
        alert.icon = NSWorkspace.shared.icon(forFile: app.url.path)
        alert.addButton(withTitle: String(localized: "Trasladar a la Papelera"))
        alert.addButton(withTitle: String(localized: "Cancelar"))
        alert.buttons.first?.hasDestructiveAction = true
        if !leftovers.isEmpty {
            // Borrado completo: también sus datos y ajustes (desmarcado por defecto)
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Borrar también sus datos y ajustes (\(leftovers.count))")
            alert.suppressionButton?.state = .off
        }

        present(alert, in: window) { response in
            guard response == .alertFirstButtonReturn else {
                completion(false)
                return
            }
            let alsoData = alert.suppressionButton?.state == .on
            NSWorkspace.shared.recycle([app.url]) { trashed, error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let error {
                            present(NSAlert(error: error), in: window) { _ in }
                            completion(false)
                            return
                        }
                        // Los datos solo después de que la app se haya borrado bien.
                        // Si alguno no se puede (p. ej. un contenedor protegido), se deja.
                        if alsoData && !trashed.isEmpty { NSWorkspace.shared.recycle(leftovers) }
                        completion(!trashed.isEmpty)
                    }
                }
            }
        }
    }

    /// Carpetas y archivos de datos que llevan exactamente el identificador de la app.
    /// Solo nombres exactos: nunca se toca nada de otra app.
    static func dataFolders(for app: AppEntry) -> [URL] {
        let id = app.id
        guard id.contains("."), !id.hasPrefix("/"), !id.hasPrefix("com.apple.") else { return [] }
        let lib = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let candidates = [
            "Application Support/\(id)",
            "Caches/\(id)",
            "Preferences/\(id).plist",
            "Saved Application State/\(id).savedState",
            "HTTPStorages/\(id)",
            "HTTPStorages/\(id).binarycookies",
            "WebKit/\(id)",
            "Logs/\(id)",
            "Containers/\(id)",
            "Application Scripts/\(id)",
        ]
        return candidates
            .map { lib.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func present(_ alert: NSAlert, in window: NSWindow?, handler: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window, window.isVisible {
            alert.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { handler(response) }
            }
        } else {
            handler(alert.runModal())
        }
    }
}
