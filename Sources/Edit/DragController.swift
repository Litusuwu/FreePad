import AppKit
import SwiftUI

/// Gestiona un solo gesto por icono (DragGesture con distancia mínima 0) y lo clasifica:
/// toque → abrir · pulsación larga → modo edición · movimiento → arrastrar.
/// Así no hay conflictos entre gestos ni retrasos al hacer clic.
@MainActor
final class DragController {
    unowned let model: LaunchpadModel

    private struct Press {
        let itemID: String
        let source: DragSession.Source
        let start: CGPoint
        var longPressed = false
        var dragging = false
    }

    private var press: Press?
    private var longPressTimer: Timer?
    private var edgeTimer: Timer?
    private var edgeDirection = 0
    private var hoverTimer: Timer?
    private var hoverCandidate: String?
    /// Reordenar espera a que el icono se detenga un momento: si se hiciera al instante, el
    /// icono de destino se apartaría antes de llegar a su centro y nunca se podría crear una carpeta.
    private var reorderTimer: Timer?
    private var reorderCandidate: (page: Int, index: Int)?
    /// Inicio del gesto que se entregó al sistema: sus eventos sueltos se ignoran.
    private var handedOffStart: CGPoint?

    init(model: LaunchpadModel) {
        self.model = model
    }

    // MARK: entrada desde las vistas

    func changed(itemID: String, source: DragSession.Source, value: DragGesture.Value) {
        changed(itemID: itemID, source: source, start: value.startLocation, location: value.location)
    }

    func ended(itemID: String, source: DragSession.Source, value: DragGesture.Value) {
        ended(itemID: itemID, source: source, location: value.location)
    }

    func changed(itemID: String, source: DragSession.Source, start: CGPoint, location: CGPoint) {
        let translation = CGSize(width: location.x - start.x, height: location.y - start.y)
        if start == handedOffStart || model.drag?.handedOff == true { return }
        if press?.itemID != itemID || press?.start != start {
            cancelAll()
            press = Press(itemID: itemID, source: source, start: start)
            model.pressedItemID = itemID
            longPressTimer = Self.timer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.longPressFired() }
            }
        }
        guard var p = press else { return }
        let distance = hypot(translation.width, translation.height)
        if !p.dragging, distance > 5, model.query.isEmpty {
            p.dragging = true
            press = p
            longPressTimer?.invalidate()
            beginDrag(itemID: itemID, source: source, start: start, location: location)
        }
        if p.dragging { updateDrag(location: location) }
    }

    func ended(itemID: String, source: DragSession.Source, location: CGPoint) {
        longPressTimer?.invalidate()
        model.pressedItemID = nil
        guard let p = press, p.itemID == itemID else { press = nil; return }
        press = nil
        if p.dragging {
            endDrag(location: location)
        } else if !p.longPressed {
            tap(itemID: itemID, source: source)
        }
    }

    private func tap(itemID: String, source: DragSession.Source) {
        switch source {
        case .grid:
            model.activate(itemID: itemID)
        case .folder:
            guard !model.isEditing, let id = appID(from: itemID),
                  let app = model.apps[id] else { return }
            model.launch(app)
        }
    }

    private func longPressFired() {
        guard var p = press, !p.dragging else { return }
        p.longPressed = true
        press = p
        model.pressedItemID = nil
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        withAnimation(model.springAnimation) { model.isEditing = true }
    }

    // MARK: arrastre

    private func beginDrag(itemID: String, source: DragSession.Source, start: CGPoint, location: CGPoint) {
        let center = iconCenter(itemID: itemID, source: source) ?? start
        let session = DragSession(itemID: itemID, source: source, location: location,
                                  grabOffset: CGSize(width: start.x - center.x, height: start.y - center.y))
        model.drag = session
        model.pressedItemID = nil
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(model.springAnimation) {
            model.draggingItemID = itemID
            model.isEditing = true
        }
    }

    private func updateDrag(location: CGPoint) {
        guard let session = model.drag else { return }
        session.location = location
        // Hacia el Dock: el arrastre pasa a ser del sistema para que el Dock pueda recibir la app
        if isOverDock(location), let id = appID(from: session.itemID), let app = model.apps[id] {
            handOff(session, app: app)
            return
        }
        updateInternal(session)
    }

    private func updateInternal(_ session: DragSession) {
        switch session.source {
        case .grid:
            updateGridDrag(session)
        case .folder(let fid):
            guard let folder = model.layout.folder(fid) else { return }
            let panel = model.folderPanelFrame(folder).insetBy(dx: -24, dy: -24)
            let outside = !panel.contains(session.iconCenter)
            if outside != session.outsideFolder {
                withAnimation(model.springAnimation) { session.outsideFolder = outside }
            }
            if !outside { updateFolderDrag(session, folder: folder) }
        }
    }

    private func updateGridDrag(_ session: DragSession) {
        let m = model.metrics
        let p = session.iconCenter

        // Pasar de página al dejar el icono en el borde (sin contar el Dock lateral)
        let edge: CGFloat = 44
        if session.location.x < m.dock.left + edge { armEdge(-1) }
        else if session.location.x > m.size.width - m.dock.right - edge { armEdge(1) }
        else { disarmEdge() }

        let page = model.pager.page
        let pageItems = model.layout.pages.indices.contains(page) ? model.layout.pages[page] : []
        let slot = m.slot(at: p)

        // ¿Encima de otro icono? → intención de carpeta (tras una breve pausa)
        if slot < pageItems.count, pageItems[slot].id != session.itemID,
           session.itemID.hasPrefix("app:"), m.isOverIcon(p, slot: slot) {
            cancelReorder()
            let target = pageItems[slot].id
            if hoverCandidate != target {
                hoverCandidate = target
                hoverTimer?.invalidate()
                hoverTimer = Self.timer(withTimeInterval: 0.32, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let s = self.model.drag, self.hoverCandidate == target else { return }
                        DebugLog.write("folder target \(target)")
                        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                        withAnimation(self.model.springAnimation) { s.folderTargetID = target }
                    }
                }
            }
            return
        }
        clearHover(session)

        // Reordenar: los demás iconos se apartan con un muelle, tras una pausa breve
        guard let pos = model.layout.position(of: session.itemID) else { return }
        let count = pageItems.count - (pos.page == page ? 1 : 0)
        let index = min(slot, max(count, 0))
        guard pos.page != page || pos.index != index else { cancelReorder(); return }
        if let c = reorderCandidate, c.page == page, c.index == index { return }   // ya en espera
        cancelReorder()
        reorderCandidate = (page, index)
        reorderTimer = Self.timer(withTimeInterval: 0.16, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let c = self.reorderCandidate, let s = self.model.drag,
                      s.folderTargetID == nil, !s.handedOff else { return }
                self.reorderCandidate = nil
                DebugLog.write("reorder → page \(c.page) index \(c.index)")
                self.model.setLayout(LayoutEngine.move(self.model.layout, itemID: s.itemID, toPage: c.page,
                                                       index: c.index, capacity: self.model.settings.capacity))
            }
        }
    }

    private func cancelReorder() {
        reorderTimer?.invalidate()
        reorderTimer = nil
        reorderCandidate = nil
    }

    private func updateFolderDrag(_ session: DragSession, folder: Folder) {
        guard let appID = appID(from: session.itemID),
              let from = folder.apps.firstIndex(of: appID) else { return }
        let panel = model.folderPanelFrame(folder)
        let fm = FolderMetrics(grid: model.metrics, appCount: folder.apps.count)
        let local = CGPoint(x: session.iconCenter.x - panel.minX, y: session.iconCenter.y - panel.minY)
        let slot = min(fm.slot(at: local, page: model.folderPager.page), folder.apps.count - 1)
        if slot != from {
            model.setLayout(LayoutEngine.moveInFolder(model.layout, folderID: folder.id, appID: appID, to: slot))
        }
    }

    private func clearHover(_ session: DragSession) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverCandidate = nil
        if session.folderTargetID != nil {
            withAnimation(model.springAnimation) { session.folderTargetID = nil }
        }
    }

    private func endDrag(location: CGPoint) {
        disarmEdge()
        hoverTimer?.invalidate()
        guard let session = model.drag else { return }
        DebugLog.write("drop \(session.itemID) target=\(session.folderTargetID ?? "-")")
        // Soltar en un hueco sin haber esperado: se coloca ahí igualmente
        if let c = reorderCandidate, session.folderTargetID == nil, session.source == .grid {
            model.setLayout(LayoutEngine.move(model.layout, itemID: session.itemID, toPage: c.page,
                                              index: c.index, capacity: model.settings.capacity))
        }
        cancelReorder()
        session.location = location
        let cap = model.settings.capacity
        var finalCenter: CGPoint?
        var shrink = false

        switch session.source {
        case .grid:
            if let target = session.folderTargetID, let appID = appID(from: session.itemID) {
                let combined = LayoutEngine.combine(model.layout, dragged: appID, onto: target,
                                                    folderName: { self.model.folderName(for: $0, $1) }, capacity: cap)
                if target.hasPrefix("app:"),
                   let folder = combined.pages.joined().compactMap(\.folder).first(where: { $0.apps.contains(appID) }) {
                    model.cellAliases[LayoutItem.folder(folder).id] = target
                }
                model.setLayout(combined)
                // Destino: su mini-casilla dentro del icono de la carpeta, ya en su sitio final
                // (si la app venía de antes, la carpeta se corre una casilla)
                if let folder = combined.pages.joined().compactMap(\.folder).first(where: { $0.apps.contains(appID) }),
                   let slot = folder.apps.firstIndex(of: appID),
                   let c = iconCenter(itemID: LayoutItem.folder(folder).id, source: .grid) {
                    let o = FolderGlyphGeometry.offset(slot: slot, size: model.metrics.iconSize)
                    finalCenter = CGPoint(x: c.x + o.width, y: c.y + o.height)
                }
                shrink = true
            } else {
                model.setLayout(LayoutEngine.normalize(model.layout, capacity: cap))
                finalCenter = iconCenter(itemID: session.itemID, source: .grid)
            }
        case .folder(let fid):
            if session.outsideFolder, let appID = appID(from: session.itemID) {
                let m = model.metrics
                let page = model.pager.page
                let pageCount = model.layout.pages.indices.contains(page) ? model.layout.pages[page].count : 0
                let index = min(m.slot(at: session.iconCenter), pageCount)
                model.setLayout(LayoutEngine.removeFromFolder(model.layout, appID: appID, folderID: fid,
                                                              toPage: page, index: index, capacity: cap))
                model.closeFolder(animated: true)
                finalCenter = iconCenter(itemID: session.itemID, source: .grid)
            } else {
                finalCenter = iconCenter(itemID: session.itemID, source: session.source)
            }
        }

        model.pager.pageCount = model.layout.pageCount
        let end = finalCenter ?? session.iconCenter
        withAnimation(model.springAnimation, completionCriteria: .logicallyComplete) {
            session.location = CGPoint(x: end.x + session.grabOffset.width, y: end.y + session.grabOffset.height)
            session.lifted = false
            if shrink { session.mergingIntoFolder = true }
        } completion: { [weak self] in
            guard let self, self.model.drag === session else { return }
            self.model.drag = nil
            self.model.draggingItemID = nil
        }
    }

    // MARK: arrastre hacia el Dock

    private func isOverDock(_ p: CGPoint) -> Bool {
        let d = model.dock, size = model.screenSize
        // A lo largo, solo donde está el Dock (con un margen); si no se sabe, todo el borde
        let margin: CGFloat = 40
        let r = model.dockRect
        let alongX = r.map { p.x > $0.minX - margin && p.x < $0.maxX + margin } ?? true
        let alongY = r.map { p.y > $0.minY - margin && p.y < $0.maxY + margin } ?? true
        return (d.bottom > 0 && p.y > size.height - d.bottom && alongX)
            || (d.left > 0 && p.x < d.left && alongY)
            || (d.right > 0 && p.x > size.width - d.right && alongY)
    }

    private func handOff(_ session: DragSession, app: AppEntry) {
        guard let begin = model.onBeginSystemDrag else { return }
        cancelReorder()
        let size = model.metrics.iconSize * 1.12
        let c = session.iconCenter
        let frame = CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)
        guard begin(app, model.icons[app.id], frame) else { return }
        disarmEdge()
        clearHover(session)
        longPressTimer?.invalidate()
        handedOffStart = press?.start
        press = nil                     // el ratón ahora lo gestiona el arrastre del sistema
        session.handedOff = true
    }

    /// El arrastre del sistema se mueve sobre FreePad: se sigue reordenando.
    func systemDragMoved(to p: CGPoint) {
        guard let session = model.drag, session.handedOff else { return }
        session.location = p
        if isOverDock(p) { disarmEdge(); return }
        updateInternal(session)
    }

    /// Se soltó sobre FreePad: el icono vuelve a dibujarse aquí y se coloca.
    func systemDragDropped(at p: CGPoint) -> Bool {
        guard let session = model.drag, session.handedOff else { return false }
        session.handedOff = false
        endDrag(location: p)
        return true
    }

    /// Terminó el arrastre del sistema. Si el Dock lo aceptó, la app se añadió al Dock
    /// (y sigue en FreePad, como en el original). Si nadie lo aceptó, vuelve a su sitio.
    func systemDragEnded(operation: NSDragOperation, at p: CGPoint) {
        handedOffStart = nil
        guard let session = model.drag, session.handedOff else { return }
        disarmEdge()
        if operation.isEmpty {
            session.handedOff = false
            endDrag(location: p)
        } else {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            model.setLayout(LayoutEngine.normalize(model.layout, capacity: model.settings.capacity))
            withAnimation(model.springAnimation) {
                model.drag = nil
                model.draggingItemID = nil
            }
        }
    }

    // MARK: borde de página

    private func armEdge(_ dir: Int) {
        guard edgeDirection != dir else { return }
        edgeDirection = dir
        edgeTimer?.invalidate()
        edgeTimer = Self.timer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flipPage() }
        }
    }

    private func disarmEdge() {
        edgeDirection = 0
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    private func flipPage() {
        guard let session = model.drag, session.source == .grid else { return }
        let next = model.pager.page + edgeDirection
        guard next >= 0 else { return }
        if next >= model.layout.pages.count {
            // Página nueva al final (si el icono no está ya solo en la última)
            guard let last = model.layout.pages.last, !(last.count == 1 && last[0].id == session.itemID) else { return }
            var l = model.layout
            l.pages.append([])
            model.layout = l
        }
        model.pager.pageCount = model.layout.pages.count
        model.pager.go(to: next)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        updateGridDrag(session)
    }

    // MARK: geometría

    /// Centro del icono en coordenadas de la pantalla (espacio "root").
    func iconCenter(itemID: String, source: DragSession.Source) -> CGPoint? {
        let m = model.metrics
        switch source {
        case .grid:
            guard let pos = model.layout.position(of: itemID) else { return nil }
            let c = m.iconCenter(slot: pos.index)
            return CGPoint(x: c.x + (CGFloat(pos.page) - model.pager.offset) * m.size.width, y: c.y)
        case .folder(let fid):
            guard let folder = model.layout.folder(fid), let appID = appID(from: itemID),
                  let idx = folder.apps.firstIndex(of: appID) else { return nil }
            let panel = model.folderPanelFrame(folder)
            let fm = FolderMetrics(grid: m, appCount: folder.apps.count)
            let c = fm.center(slot: idx)
            return CGPoint(x: panel.minX + c.x - model.folderPager.offset * panel.width,
                           y: panel.minY + c.y - 10)
        }
    }

    private func appID(from itemID: String) -> String? {
        itemID.hasPrefix("app:") ? String(itemID.dropFirst(4)) : nil
    }

    /// Temporizador que también corre con el botón del ratón apretado: con `scheduledTimer`
    /// (modo por defecto) el run loop está en modo de seguimiento durante el arrastre y no se
    /// dispara hasta soltar, así que ni la carpeta se formaba ni los iconos se apartaban.
    private static func timer(withTimeInterval interval: TimeInterval, repeats: Bool,
                              block: @escaping @Sendable (Timer) -> Void) -> Timer {
        let t = Timer(timeInterval: interval, repeats: repeats, block: block)
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    private func cancelAll() {
        longPressTimer?.invalidate()
        disarmEdge()
        hoverTimer?.invalidate()
        hoverCandidate = nil
        cancelReorder()
    }
}
