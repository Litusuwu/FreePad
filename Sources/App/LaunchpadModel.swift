import AppKit
import SwiftUI

/// Estado de un arrastre en curso. Va aparte del modelo para que solo la capa flotante
/// se redibuje a cada movimiento del ratón (no toda la cuadrícula).
@MainActor @Observable
final class DragSession {
    let itemID: String
    let source: Source
    var location: CGPoint
    var grabOffset: CGSize
    var lifted = true
    var outsideFolder = false
    var folderTargetID: String?
    var mergingIntoFolder = false
    /// El arrastre pasó a ser un arrastre del sistema (hacia el Dock): lo dibuja macOS.
    var handedOff = false

    enum Source: Equatable { case grid, folder(UUID) }

    init(itemID: String, source: Source, location: CGPoint, grabOffset: CGSize) {
        self.itemID = itemID
        self.source = source
        self.location = location
        self.grabOffset = grabOffset
    }

    var iconCenter: CGPoint {
        CGPoint(x: location.x - grabOffset.width, y: location.y - grabOffset.height)
    }
}

@MainActor @Observable
final class LaunchpadModel {
    let settings: AppSettings

    // Datos
    private(set) var apps: [String: AppEntry] = [:]
    var layout = Layout()
    private(set) var icons: [String: CGImage] = [:]
    private(set) var isLoaded = false

    // Presentación
    var presented = false
    var backdrop: CGImage?
    var screenSize: CGSize = CGSize(width: 1440, height: 900)
    var menuBarHeight: CGFloat = 0
    /// Altura de la franja que tapa la barra de menús (aunque esté en ocultación automática).
    var menuBarCoverHeight: CGFloat = 0
    var dock = DockInsets.zero
    /// Rectángulo real del Dock en esta pantalla (origen arriba); nil si no está en ella.
    var dockRect: CGRect?

    // Búsqueda
    var query = "" { didSet { if query != oldValue { updateResults() } } }
    /// ⌘A en el buscador: todo el texto seleccionado (lo siguiente que escribas lo reemplaza).
    var querySelected = false
    private(set) var results: [AppEntry] = []
    var selection = 0 { didSet { followSelection() } }

    // Edición
    var isEditing = false
    var optionHeld = false
    var jiggling: Bool { (isEditing || optionHeld) && query.isEmpty }
    @ObservationIgnored var pendingDelete: AppEntry?

    // Carpeta abierta
    var openFolderID: UUID?
    var folderOpen = false              // true mientras está abierta (anima la transformación)
    var isRenaming = false
    /// Abrir la carpeta con el nombre listo para editar (menú "Renombrar carpeta").
    var renameOnOpen = false
    /// Identidad visual de una casilla: una carpeta creada al soltar sobre una app conserva la
    /// de esa app, para que la casilla se transforme y se deslice en vez de desaparecer y aparecer.
    var cellAliases: [String: String] = [:]

    // Arrastre
    var drag: DragSession?
    /// Para ocultar el icono original mientras se arrastra su copia (no depende del movimiento).
    var draggingItemID: String?
    /// Icono pulsado (se oscurece como en el original).
    var pressedItemID: String?

    // Paginadores
    let pager = PagerPhysics()
    let folderPager = PagerPhysics()
    let resultsPager = PagerPhysics()

    // Acciones que pone el controlador
    @ObservationIgnored var onLaunch: ((AppEntry) -> Void)?
    @ObservationIgnored var onDismiss: (() -> Void)?
    @ObservationIgnored var onShowSettings: (() -> Void)?
    @ObservationIgnored var onQuit: (() -> Void)?
    /// Empieza un arrastre real de macOS con la app (para soltarla en el Dock).
    /// `frame`: marco del icono en coordenadas de la pantalla de FreePad (origen arriba).
    @ObservationIgnored var onBeginSystemDrag: ((AppEntry, CGImage?, CGRect) -> Bool)?
    @ObservationIgnored var onDelete: ((AppEntry) -> Void)?

    @ObservationIgnored private var saveWork: DispatchWorkItem?

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: geometría

    var metrics: GridMetrics {
        GridMetrics(size: screenSize, rows: settings.rows, columns: settings.columns,
                    menuBarHeight: menuBarHeight, dock: dock)
    }

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var springAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.34, dampingFraction: 0.84)
    }

    // MARK: carga

    func updateApps(_ list: [AppEntry]) {
        var dict: [String: AppEntry] = [:]
        for a in list { dict[a.id] = a }
        let firstLoad = !isLoaded
        apps = dict

        let cap = settings.capacity
        if firstLoad {
            if let saved = LayoutStore.load() {
                layout = LayoutEngine.merge(saved, installed: sortedForDefault(list).flat, capacity: cap)
            } else {
                let sorted = sortedForDefault(list)
                layout = LayoutEngine.defaultLayout(primary: sorted.primary, utilities: sorted.utilities, capacity: cap)
            }
            isLoaded = true
        } else {
            withAnimation(springAnimation) {
                layout = LayoutEngine.merge(layout, installed: sortedForDefault(list).flat, capacity: cap)
            }
        }
        pager.pageCount = layout.pageCount
        updateResults()
        scheduleSave()
        loadIcons(for: list.filter { icons[$0.id] == nil })
    }

    /// Primero las apps de Apple en /System/Applications, luego el resto por nombre.
    private func sortedForDefault(_ list: [AppEntry]) -> (primary: [String], utilities: [String], flat: [String]) {
        let byName: (AppEntry, AppEntry) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let system = list.filter { $0.isSystem && !$0.isSystemUtility }.sorted(by: byName)
        let utilities = list.filter { $0.isSystemUtility }.sorted(by: byName)
        let others = list.filter { !$0.isSystem && !$0.isSystemUtility }.sorted(by: byName)
        let primary = (system + others).map(\.id)
        return (primary, utilities.map(\.id), primary + utilities.map(\.id))
    }

    func reloadIcons() {
        icons = [:]
        loadIcons(for: Array(apps.values))
    }

    private func loadIcons(for list: [AppEntry]) {
        guard !list.isEmpty else { return }
        let appearance = NSApp.effectiveAppearance
        Task { [weak self] in
            let rendered = await IconCache.render(list, appearance: appearance)
            guard let self else { return }
            var merged = self.icons
            merged.merge(rendered) { _, new in new }
            self.icons = merged     // una sola asignación → un solo redibujado
        }
    }

    func resetLayout() {
        LayoutStore.reset()
        let sorted = sortedForDefault(Array(apps.values))
        withAnimation(springAnimation) {
            layout = LayoutEngine.defaultLayout(primary: sorted.primary, utilities: sorted.utilities, capacity: settings.capacity)
        }
        pager.pageCount = layout.pageCount
        pager.jump(to: 0)
        scheduleSave()
    }

    func gridDidChange() {
        withAnimation(springAnimation) {
            layout = LayoutEngine.reflow(layout, capacity: settings.capacity)
        }
        pager.pageCount = layout.pageCount
        scheduleSave()
    }

    func scheduleSave() {
        saveWork?.cancel()
        let snapshot = layout
        let work = DispatchWorkItem { LayoutStore.save(snapshot) }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func setLayout(_ new: Layout, animated: Bool = true) {
        guard new != layout else { return }
        if animated {
            withAnimation(springAnimation) { layout = new }
        } else {
            layout = new
        }
        pager.pageCount = layout.pageCount
        scheduleSave()
    }

    // MARK: búsqueda

    private func updateResults() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            results = []
            return
        }
        let folded = q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        var scored: [(AppEntry, Int)] = []
        for app in apps.values {
            let name = app.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if name.hasPrefix(folded) {
                scored.append((app, 0))
            } else if name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "." }).contains(where: { $0.hasPrefix(folded) }) {
                scored.append((app, 1))
            } else if name.contains(folded) {
                scored.append((app, 2))
            } else if initials(name).hasPrefix(folded) {
                scored.append((app, 3))
            }
        }
        results = scored.sorted {
            $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending
        }.map(\.0)
        selection = 0
        resultsPager.pageCount = max(1, Int(ceil(Double(results.count) / Double(settings.capacity))))
        resultsPager.jump(to: 0)
    }

    private func initials(_ s: String) -> String {
        String(s.split(separator: " ").compactMap(\.first))
    }

    private func followSelection() {
        guard !results.isEmpty else { return }
        let p = selection / max(settings.capacity, 1)
        if p != resultsPager.page { resultsPager.go(to: p) }
    }

    func moveSelection(dx: Int, dy: Int) {
        guard !results.isEmpty else { return }
        let next = selection + dx + dy * settings.columns
        selection = max(0, min(results.count - 1, next))
    }

    func launchSelection() {
        guard results.indices.contains(selection) else { return }
        launch(results[selection])
    }

    // MARK: acciones

    func launch(_ app: AppEntry) {
        onLaunch?(app)
    }

    func activate(itemID: String) {
        guard let item = layout.item(itemID) else { return }
        switch item {
        case .app(let id):
            if isEditing { return }
            if let app = apps[id] { launch(app) }
        case .folder(let f):
            openFolder(f.id)
        }
    }

    func openFolder(_ id: UUID) {
        guard openFolderID == nil else { return }
        openFolderID = id
        folderPager.pageCount = 1
        folderPager.jump(to: 0)
        Task { @MainActor [weak self] in
            guard let self else { return }
            withAnimation(self.springAnimation) { self.folderOpen = true }
        }
    }

    func closeFolder(animated: Bool = true) {
        guard openFolderID != nil else { return }
        isRenaming = false
        if animated {
            withAnimation(springAnimation, completionCriteria: .logicallyComplete) {
                folderOpen = false
            } completion: { [weak self] in
                guard let self, !self.folderOpen else { return }
                self.openFolderID = nil
            }
        } else {
            folderOpen = false
            openFolderID = nil
        }
    }

    /// Deshace una carpeta: sus apps quedan sueltas en su lugar.
    func dissolveFolder(_ id: UUID) {
        if openFolderID == id { closeFolder(animated: false) }
        setLayout(LayoutEngine.dissolveFolder(layout, folderID: id, capacity: settings.capacity))
    }

    func startRenaming(_ id: UUID) {
        renameOnOpen = true
        openFolder(id)
    }

    func renameFolder(_ id: UUID, to name: String) {
        setLayout(LayoutEngine.renameFolder(layout, folderID: id, to: name), animated: false)
    }

    func requestDelete(_ app: AppEntry) {
        onDelete?(app)
    }

    func removeFromFolder(appID: String, folderID: UUID) {
        let page = pager.page
        let index = layout.pages.indices.contains(page) ? layout.pages[page].count : 0
        setLayout(LayoutEngine.removeFromFolder(layout, appID: appID, folderID: folderID,
                                                toPage: page, index: index, capacity: settings.capacity))
        if layout.folder(folderID) == nil { closeFolder(animated: false) }
    }

    /// Esc: cierra FreePad. Antes, si hay una carpeta abierta o el modo edición, sale de eso.
    func escape() {
        if openFolderID != nil {
            closeFolder()
        } else if isEditing {
            withAnimation(springAnimation) { isEditing = false }
        } else {
            onDismiss?()
        }
    }

    /// Clic en un espacio vacío.
    func backgroundTapped() {
        if isEditing {
            withAnimation(springAnimation) { isEditing = false }
        } else if openFolderID != nil {
            closeFolder()
        } else {
            onDismiss?()
        }
    }

    /// Se llama justo antes de mostrarse.
    func prepareForPresentation() {
        query = ""
        querySelected = false
        isEditing = false
        optionHeld = false
        closeFolder(animated: false)
        drag = nil
        draggingItemID = nil
    }

    // MARK: ayudas para las vistas

    func folderName(for a: String, _ b: String) -> String {
        CategoryNames.folderName(apps[a], apps[b])
    }

    /// Marco del panel de una carpeta abierta (centrado en la pantalla).
    func folderPanelFrame(_ folder: Folder) -> CGRect {
        let fm = FolderMetrics(grid: metrics, appCount: folder.apps.count)
        let w = fm.panelSize.width, h = fm.panelSize.height
        let y = max(menuBarHeight + 40, (screenSize.height - h) / 2 - 20)
        return CGRect(x: metrics.gridRect.midX - w / 2, y: y, width: w, height: h)
    }

    var currentFolder: Folder? {
        guard let id = openFolderID else { return nil }
        return layout.folder(id)
    }
}
