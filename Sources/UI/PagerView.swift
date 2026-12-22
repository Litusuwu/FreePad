import SwiftUI
import AppKit

/// Desplaza el contenido según el paginador. Solo este modificador lee `offset`,
/// así a 120 Hz SwiftUI solo actualiza una transformación, sin rehacer la cuadrícula.
struct PagerOffset: ViewModifier {
    let pager: PagerPhysics
    let width: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: -pager.offset * width)
    }
}

private struct Placed: Identifiable {
    let item: LayoutItem
    let page: Int
    let index: Int
    let id: String
}

/// Todas las páginas en una sola tira y un solo ForEach: así un icono que pasa de una
/// página a otra se desliza en vez de desaparecer y aparecer.
struct PagesStrip: View {
    let model: LaunchpadModel
    let controller: DragController

    var body: some View {
        let m = model.metrics
        let pages = model.layout.pages
        let placed: [Placed] = pages.enumerated().flatMap { p, items in
            items.enumerated().map {
                Placed(item: $0.element, page: p, index: $0.offset,
                       id: model.cellAliases[$0.element.id] ?? $0.element.id)
            }
        }
        let visiblePage = model.pager.page

        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: m.size.width * CGFloat(max(pages.count, 1)), height: m.size.height)
                .allowsHitTesting(false)
            ForEach(placed) { p in
                GridCell(item: p.item, source: .grid, model: model, controller: controller,
                         iconSize: m.iconSize, labelWidth: m.labelWidth,
                         // solo tiemblan la página visible y sus vecinas (ahorra trabajo)
                         nearVisible: abs(p.page - visiblePage) <= 1)
                    .position(m.center(page: p.page, slot: p.index))
                    // Carpeta que se crea o se deshace, app nueva o borrada: aparece y desaparece
                    // encogiéndose, en vez de un fundido seco
                    // Al soltar sobre otra app, la carpeta ya formada sustituye a la app sin saltos
                    .transition(model.drag?.folderTargetID != nil
                                ? .identity : .scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .modifier(PagerOffset(pager: model.pager, width: m.size.width))
        .frame(width: m.size.width, height: m.size.height, alignment: .topLeading)
    }
}

/// Una casilla de la cuadrícula (o de una carpeta): icono, estados y gestos.
struct GridCell: View {
    let item: LayoutItem
    let source: DragSession.Source
    let model: LaunchpadModel
    let controller: DragController
    let iconSize: CGFloat
    let labelWidth: CGFloat
    var nearVisible = true

    var body: some View {
        let itemID = item.id
        let isDragged = model.draggingItemID == itemID
        let isPressed = model.pressedItemID == itemID
        let isTarget = model.drag?.folderTargetID == itemID
        let jiggle = model.jiggling && nearVisible && !isDragged

        content
            .overlay(alignment: .topLeading) {
                if model.jiggling {
                    switch item {
                    case .app(let id):
                        if let app = model.apps[id], app.isRemovable {
                            DeleteBadge { model.requestDelete(app) }
                                .offset(badgeOffset)
                        }
                    // (no en la carpeta que se acaba de crear mientras se desliza a su sitio:
                    // la ✕ aparecería ya en el destino; sale al terminar)
                    case .folder(let f) where source == .grid
                        && !(model.drag?.mergingIntoFolder == true && model.cellAliases[item.id] != nil):
                        // ✕ en una carpeta: la deshace (las apps quedan sueltas, no se borra nada)
                        DeleteBadge { withAnimation(model.springAnimation) { model.dissolveFolder(f.id) } }
                            .offset(badgeOffset)
                    default:
                        EmptyView()
                    }
                }
            }
            // Una carpeta de destino crece un poco (la app de destino ya se transforma sola)
            .scaleEffect(isTarget && item.appID == nil ? 1.1 : (isPressed ? 0.94 : 1))
            .animation(.spring(response: 0.32, dampingFraction: 0.72), value: isTarget)
            .brightness(isPressed ? -0.22 : 0)
            .modifier(Jiggle(active: jiggle, seed: itemID.hashValue))
            .opacity(isDragged ? 0 : 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("root"))
                    .onChanged { controller.changed(itemID: itemID, source: source, value: $0) }
                    .onEnded { controller.ended(itemID: itemID, source: source, value: $0) }
            )
            .contextMenu { menu }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isPressed)
    }

    /// La ✕ sobre la esquina del cuerpo visible del icono (no del marco con su margen).
    private var badgeOffset: CGSize {
        let inset = FolderGlyphGeometry.bodyInset(iconSize)
        let r = FolderGlyphGeometry.radius(iconSize)
        // centro de la ✕ sobre el arco de la esquina redondeada
        let corner = inset + r * 0.29
        return CGSize(width: (labelWidth - iconSize) / 2 + corner - 11, height: corner - 11)
    }

    @ViewBuilder private var content: some View {
        if source == .grid {
            gridTile
        } else {
            folderContent
        }
    }

    /// Una sola vista para app, carpeta en formación y carpeta (ver GridTile). Es una propiedad
    /// normal, no un @ViewBuilder: un switch de ViewBuilder daría a cada caso una identidad
    /// distinta y la app se sustituiría por la carpeta en vez de transformarse.
    private var gridTile: GridTile {
        switch item {
        case .app(let id):
            return tile(name: model.apps[id]?.name ?? "", apps: [id], isFolder: false)
        case .folder(let f):
            return tile(name: CategoryNames.display(f.name), apps: f.apps, isFolder: true,
                        glassVisible: model.openFolderID != f.id)
        }
    }

    private func tile(name: String, apps: [String], isFolder: Bool, glassVisible: Bool = true) -> GridTile {
        GridTile(name: name, apps: apps, icons: model.icons, iconSize: iconSize, labelWidth: labelWidth,
                 glass: model.settings.glass, isFolder: isFolder,
                 forming: model.drag?.folderTargetID == item.id, glassVisible: glassVisible)
    }

    @ViewBuilder private var folderContent: some View {
        switch item {
        case .app(let id):
            AppIconTile(name: model.apps[id]?.name ?? "", icon: model.icons[id],
                        iconSize: iconSize, labelWidth: labelWidth)
        case .folder(let f):
            FolderTile(folder: f, icons: model.icons, iconSize: iconSize, labelWidth: labelWidth,
                       glass: model.settings.glass, glassVisible: model.openFolderID != f.id)
        }
    }

    @ViewBuilder private var menu: some View {
        switch item {
        case .app(let id):
            if let app = model.apps[id] {
                Button("Abrir") { model.launch(app) }
                if DockVisibility.isInDock(bundleID: app.id) {
                    Button("Quitar del Dock") { DockVisibility.removeFromDock(bundleID: app.id) }
                } else {
                    Button("Añadir al Dock") { DockVisibility.addToDock(app) }
                }
                Button("Mostrar en el Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([app.url])
                    model.onDismiss?()
                }
                if case .folder(let fid) = source {
                    Button("Quitar de la carpeta") { model.removeFromFolder(appID: id, folderID: fid) }
                }
                if app.isRemovable {
                    Divider()
                    Button("Trasladar a la Papelera…", role: .destructive) { model.requestDelete(app) }
                }
            }
        case .folder(let f):
            Button("Abrir carpeta") { model.openFolder(f.id) }
            Button("Renombrar carpeta") { model.startRenaming(f.id) }
            Button("Deshacer carpeta") { withAnimation(model.springAnimation) { model.dissolveFolder(f.id) } }
        }
        Divider()
        Button(model.isEditing ? String(localized: "Terminar edición") : String(localized: "Editar disposición")) {
            withAnimation(model.springAnimation) { model.isEditing.toggle() }
        }
    }
}
