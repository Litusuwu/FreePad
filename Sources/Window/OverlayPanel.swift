import AppKit

/// Ventana sin borde a pantalla completa. Queda justo por debajo del Dock
/// (como el Launchpad original: el Dock sigue visible y su icono cierra FreePad).
/// Es un panel "no activador" (como Spotlight): recibe el teclado sin activar la app,
/// así funciona aunque macOS no nos deje pasar al frente (p. ej. al abrir con el pellizco).
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: NSScreen.main?.frame ?? .zero,
                   styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        // Se abre en el escritorio actual y pertenece solo a él: al cambiar de escritorio
        // se va deslizando con el escritorio anterior (como el original) y luego se cierra.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        // Ojo: no tocar isFloatingPanel aquí, cambia `level` a .normal/.floating.
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
