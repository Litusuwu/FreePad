import AppKit
import SwiftUI

/// Muestra y oculta FreePad, y recibe teclado y scroll.
/// La ventana y la vista se crean una sola vez y luego solo se muestran u ocultan:
/// así abrir no tarda nada.
@MainActor
final class OverlayController {
    let model: LaunchpadModel
    let drag: DragController
    private let panel = OverlayPanel()
    private let menuBarCover = MenuBarCoverPanel()
    private let hosting: NSHostingView<RootView>
    private let container = DropContainerView(frame: .zero)
    private let dragSource = SystemDragSource()
    private let wallpaper = WallpaperBackdrop()
    private var monitors: [Any] = []
    private var previousApp: NSRunningApplication?
    private(set) var isVisible = false
    private var hideGeneration = 0
    private var shownAt: TimeInterval = 0
    /// Marcos de las ventanas antes de mostrar el Dock (para devolverlas al cerrar).
    private var savedWindows: [WindowFrames.Saved] = []
    private var dockGeneration = 0
    /// Esc como atajo global solo mientras FreePad está abierto: funciona aunque
    /// otra ventana (Spotlight, una alerta...) tenga el foco del teclado.
    private let escapeKey = HotKey(id: 2)
    private var debugHooks: DebugHooks?

    init(model: LaunchpadModel) {
        self.model = model
        self.drag = DragController(model: model)
        hosting = NSHostingView(rootView: RootView(model: model, controller: drag))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        hosting.frame = container.bounds
        container.onMove = { [weak self] p in self?.drag.systemDragMoved(to: p) }
        container.onDrop = { [weak self] p in self?.drag.systemDragDropped(at: p) ?? false }
        debugHooks = DebugHooks(overlay: self, model: model, drag: drag)
        dragSource.onEnded = { [weak self] op, screenPoint in
            guard let self else { return }
            let inWindow = self.panel.convertPoint(fromScreen: screenPoint)
            self.drag.systemDragEnded(operation: op, at: self.container.convert(inWindow, from: nil))
        }
        DebugLog.write("hosting dragged types: \(hosting.registeredDraggedTypes.map(\.rawValue))")
        model.onBeginSystemDrag = { [weak self] app, icon, frame in
            self?.beginSystemDrag(app: app, icon: icon, frame: frame) ?? false
        }
        let coverHosting = NSHostingView(rootView: MenuBarCoverView(model: model))
        coverHosting.sizingOptions = []
        coverHosting.safeAreaRegions = []
        menuBarCover.contentView = coverHosting

        model.pager.window = panel
        model.folderPager.window = panel
        model.resultsPager.window = panel

        model.onDismiss = { [weak self] in self?.dismiss() }
        model.onLaunch = { [weak self] app in self?.launch(app) }

        installMonitors()
        wallpaper.warm()

        escapeKey.action = { [weak self] in self?.escapePressed() }

        // Si otra ventana se queda con el foco (Spotlight, otra app...), FreePad se cierra
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.panelDidResignKey() }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Cambio de escritorio: FreePad se queda en el anterior, así que se cierra ya
                if self.isVisible { self.dismissImmediately() }
                self.wallpaper.warm()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wallpaper.warm()
                if self.isVisible { self.fit(to: self.panel.screen ?? NSScreen.main) }
            }
        }
    }

    // MARK: mostrar / ocultar

    func toggle() {
        isVisible ? dismiss() : show()
    }

    func show() {
        DebugLog.write("show (visible=\(isVisible))")
        guard !isVisible else { return }
        isVisible = true
        hideGeneration += 1

        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? previousApp : front

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        fit(to: screen)
        showDockIfNeeded()

        let reduceMotion = model.reduceMotion
        model.pager.reduceMotion = reduceMotion
        model.folderPager.reduceMotion = reduceMotion
        model.resultsPager.reduceMotion = reduceMotion

        // Primer cuadro con presented = false; la animación empieza en el siguiente
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            model.prepareForPresentation()
            model.presented = false
        }
        panel.alphaValue = 1
        // Panel no activador: toma el teclado sin activar la app (la de delante sigue activa)
        panel.orderFrontRegardless()
        menuBarCover.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        shownAt = ProcessInfo.processInfo.systemUptime
        escapeKey.register(keyCode: 53, modifiers: 0)

        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isVisible else { return }
                // Por si la activación llegó tarde: asegurar el foco del teclado
                if !self.panel.isKeyWindow { self.panel.makeKeyAndOrderFront(nil) }
                DebugLog.write("shown: key=\(self.panel.isKeyWindow) active=\(NSApp.isActive) level=\(self.panel.level.rawValue)")
                withAnimation(self.openAnimation) { self.model.presented = true }
            }
        }
    }

    func dismiss(launching: Bool = false) {
        DebugLog.write("dismiss launching=\(launching) (visible=\(isVisible))")
        guard isVisible else { return }
        isVisible = false
        hideGeneration += 1
        let generation = hideGeneration
        escapeKey.unregister()
        hideDockAndRestoreWindows()

        withAnimation(launching ? .easeOut(duration: 0.2) : closeAnimation,
                      completionCriteria: .logicallyComplete) {
            model.presented = false
            model.isEditing = false
        } completion: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, generation == self.hideGeneration, !self.isVisible else { return }
                self.panel.orderOut(nil)
                self.menuBarCover.orderOut(nil)
                self.model.prepareForPresentation()
            }
        }

        // Solo si llegamos a activarnos (p. ej. tras abrir Ajustes) devolvemos el foco
        if !launching, NSApp.isActive, let prev = previousApp, !prev.isTerminated {
            prev.activate()
        }
    }

    // MARK: Dock

    /// Si el Dock se oculta solo: guardar las ventanas (fuera del hilo principal, no retrasa
    /// la apertura) y después mostrar el Dock. Sin permiso de Accesibilidad no se toca el Dock.
    private func showDockIfNeeded() {
        guard model.settings.showDock, DockVisibility.isAutoHidden else { return }
        guard WindowFrames.isTrusted else {
            // No se pide aquí: el aviso del sistema quedaría tapado por FreePad.
            // Se pide al arrancar y desde Ajustes.
            DebugLog.write("dock not shown: no Accessibility permission")
            return
        }
        dockGeneration += 1
        let generation = dockGeneration
        let me = ProcessInfo.processInfo.processIdentifier
        let pids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != me }
            .map(\.processIdentifier)
        DispatchQueue.global(qos: .userInteractive).async {
            let saved = WindowFrames.snapshot(pids: pids)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Si FreePad ya se cerró mientras tanto, no mostrar el Dock
                    guard self.isVisible, generation == self.dockGeneration else { return }
                    self.savedWindows = saved
                    DockVisibility.forceVisible()
                    DebugLog.write("dock shown; saved \(saved.count) windows")
                }
            }
        }
    }

    /// Ocultar el Dock otra vez y devolver las ventanas a como estaban. macOS y las apps
    /// reaccionan al cambio de área útil con algo de retraso, así que se repite un par de veces.
    private func hideDockAndRestoreWindows() {
        dockGeneration += 1
        guard DockVisibility.isForced else { return }
        DockVisibility.restore()
        let saved = savedWindows
        savedWindows = []
        guard !saved.isEmpty else { return }
        for delay in [0.15, 0.45, 0.9] {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) {
                WindowFrames.restore(saved)
            }
        }
        DebugLog.write("dock hidden; restoring \(saved.count) windows")
    }

    /// Arrastre real de macOS con la URL de la app (lo que entiende el Dock) y una marca
    /// propia para reconocerlo si vuelve sobre FreePad.
    private func beginSystemDrag(app: AppEntry, icon: CGImage?, frame: CGRect) -> Bool {
        guard let event = NSApp.currentEvent,
              event.type == .leftMouseDragged || event.type == .leftMouseDown else { return false }
        let item = NSPasteboardItem()
        item.setString(app.url.absoluteString, forType: .fileURL)
        item.setString(app.itemID, forType: DropContainerView.itemType)
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let image = icon.map { NSImage(cgImage: $0, size: frame.size) } ?? NSWorkspace.shared.icon(forFile: app.url.path)
        draggingItem.setDraggingFrame(frame, contents: image)
        let session = container.beginDraggingSession(with: [draggingItem], event: event, source: dragSource)
        session.animatesToStartingPositionsOnCancelOrFail = false
        session.draggingFormation = .none
        DebugLog.write("system drag \(app.id); hosting types=\(hosting.registeredDraggedTypes.map(\.rawValue))")
        return true
    }

    /// Cambió claro/oscuro: rehacer el fondo (versión clara u oscura del fondo dinámico).
    func appearanceChanged() {
        wallpaper.warm()
        if isVisible { fit(to: panel.screen ?? NSScreen.main) }
    }

    /// Cierra sin animación (p. ej. al cambiar de escritorio, cuando ya no se ve).
    func dismissImmediately() {
        DebugLog.write("dismissImmediately")
        guard isVisible else { return }
        isVisible = false
        hideGeneration += 1
        escapeKey.unregister()
        hideDockAndRestoreWindows()
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            model.presented = false
            model.prepareForPresentation()
        }
        panel.orderOut(nil)
        menuBarCover.orderOut(nil)
    }

    private func escapePressed() {
        guard isVisible else { return }
        if model.isRenaming {
            panel.makeFirstResponder(nil)   // termina de renombrar la carpeta
        } else if panel.attachedSheet != nil {
            return                          // una alerta abierta se cierra con sus botones
        } else {
            model.escape()
        }
    }

    private func panelDidResignKey() {
        DebugLog.write("panel resignKey")
        guard isVisible, panel.attachedSheet == nil, NSApp.modalWindow == nil,
              ProcessInfo.processInfo.systemUptime - shownAt > 0.4 else { return }
        // Esperar un instante: puede que el foco vuelva enseguida (menú contextual, etc.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, !self.panel.isKeyWindow,
                      self.panel.attachedSheet == nil else { return }
                self.dismiss(launching: true)
            }
        }
    }

    /// Si otra app pasa al frente (⌘⇥, clic en el Dock...), se cierra sin animación larga.
    func appDidResignActive() {
        if isVisible { dismiss(launching: true) }
    }

    private var openAnimation: Animation {
        model.reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.9)
    }

    private var closeAnimation: Animation {
        model.reduceMotion ? .easeIn(duration: 0.12) : .spring(response: 0.26, dampingFraction: 1.0)
    }

    private func fit(to screen: NSScreen?) {
        guard let screen else { return }
        panel.setFrame(screen.frame, display: false)
        let frame = screen.frame, visible = screen.visibleFrame
        model.screenSize = frame.size
        model.menuBarHeight = max(0, frame.maxY - visible.maxY)
        // Con ocultación automática visibleFrame no la descuenta: usar el grosor de la barra / muesca
        let coverHeight = max(model.menuBarHeight, NSStatusBar.system.thickness, screen.safeAreaInsets.top) + 1
        model.menuBarCoverHeight = coverHeight
        let coverTotal = coverHeight + MenuBarCoverView.feather
        menuBarCover.setFrame(NSRect(x: frame.minX, y: frame.maxY - coverTotal, width: frame.width, height: coverTotal),
                              display: false)
        model.dock = DockVisibility.insets(for: screen)
        model.dockRect = DockVisibility.localDockRect(on: screen)
        let displayID = screen.displayID
        model.backdrop = wallpaper.image(for: screen) { [weak self] img in
            guard let self, self.panel.screen?.displayID == displayID else { return }
            withAnimation(.easeOut(duration: 0.2)) { self.model.backdrop = img }
        }
        let w = frame.width
        model.pager.pageWidth = w
        model.resultsPager.pageWidth = w
        model.folderPager.pageWidth = model.currentFolder.map { model.folderPanelFrame($0).width } ?? w * 0.6
    }

    private func launch(_ app: AppEntry) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, error in
            if let error { NSLog("FreePad: no se pudo abrir \(app.name): \(error)") }
        }
        dismiss(launching: true)
    }

    // MARK: teclado y scroll

    private func installMonitors() {
        // Los monitores locales corren en el hilo principal. Se devuelve un Bool desde
        // assumeIsolated (Sendable) y el NSEvent se devuelve fuera.
        let keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            nonisolated(unsafe) let e = event
            let used = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isVisible, e.window === self.panel else { return false }
                return self.handleKey(e)
            }
            return used ? nil : event
        }
        let scroll = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            nonisolated(unsafe) let e = event
            let used = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isVisible, e.window === self.panel else { return false }
                self.handleScroll(e)
                return true
            }
            return used ? nil : event
        }
        monitors = [keys as Any, scroll as Any]
    }

    private func handleScroll(_ e: NSEvent) {
        if let folder = model.currentFolder, model.folderOpen {
            let fm = FolderMetrics(grid: model.metrics, appCount: folder.apps.count)
            model.folderPager.pageWidth = fm.panelSize.width
            model.folderPager.pageCount = fm.pageCount(apps: folder.apps.count)
            model.folderPager.handleScroll(e)
        } else if !model.query.isEmpty {
            model.resultsPager.handleScroll(e)
        } else {
            model.pager.pageCount = model.layout.pageCount
            model.pager.handleScroll(e)
        }
    }

    /// Devuelve true si la tecla se usó.
    private func handleKey(_ e: NSEvent) -> Bool {
        if e.type == .flagsChanged {
            let held = e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option
            if held != model.optionHeld {
                withAnimation(model.springAnimation) { model.optionHeld = held }
            }
            return false
        }

        // Si se está renombrando una carpeta, el campo de texto recibe todo salvo Esc
        if model.isRenaming {
            if e.keyCode == 53 { panel.makeFirstResponder(nil); return true }
            return false
        }

        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)

        // Las flechas quitan la selección del ⌘A
        if model.querySelected, [123, 124, 125, 126].contains(e.keyCode) {
            model.querySelected = false
        }

        switch e.keyCode {
        case 53: // Esc
            model.escape()
            return true
        case 36, 76: // Enter
            if !model.query.isEmpty { model.launchSelection() }
            return true
        case 123, 124: // ← →
            let dir = e.keyCode == 123 ? -1 : 1
            if !model.query.isEmpty {
                model.moveSelection(dx: dir, dy: 0)
            } else if model.currentFolder != nil {
                model.folderPager.go(to: model.folderPager.page + dir)
            } else if cmd {
                model.pager.go(to: dir < 0 ? 0 : model.layout.pageCount - 1)
            } else {
                model.pager.go(to: model.pager.page + dir)
            }
            return true
        case 125, 126: // ↓ ↑
            if !model.query.isEmpty { model.moveSelection(dx: 0, dy: e.keyCode == 125 ? 1 : -1) }
            return true
        case 51, 117: // borrar / suprimir
            if !model.query.isEmpty {
                if cmd || model.querySelected { model.query = "" } else { model.query.removeLast() }
            }
            model.querySelected = false
            return true
        default:
            break
        }

        if cmd {
            switch e.charactersIgnoringModifiers {
            case "a":
                if !model.query.isEmpty { model.querySelected = true }
                return true
            case "c", "x":
                if !model.query.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.query, forType: .string)
                    if e.charactersIgnoringModifiers == "x" { model.query = ""; model.querySelected = false }
                }
                return true
            case "v":
                if let text = NSPasteboard.general.string(forType: .string) {
                    startSearch(with: text.components(separatedBy: .newlines).first ?? "")
                }
                return true
            case "w":
                dismiss()
                return true
            case ",":
                model.onShowSettings?()
                return true
            case "q":
                model.onQuit?()
                return true
            case "f":
                return true
            default:
                return false   // ⌘Q, ⌘, ... van al menú
            }
        }
        if flags.contains(.control) { return false }

        if let chars = e.characters, !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
            startSearch(with: chars)
            return true
        }
        return false
    }

    private func startSearch(with text: String) {
        if model.currentFolder != nil { model.closeFolder(animated: false) }
        if model.isEditing { model.isEditing = false }
        withAnimation(.easeOut(duration: 0.16)) {
            if model.querySelected { model.query = text } else { model.query += text }
        }
        model.querySelected = false
    }
}
