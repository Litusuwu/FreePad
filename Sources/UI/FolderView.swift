import SwiftUI

/// Carpeta abierta. El icono de la cuadrícula se transforma en el panel de vidrio
/// (marco, radio de esquina y contenido interpolados cuadro a cuadro).
struct FolderOverlay: View {
    let model: LaunchpadModel
    let controller: DragController

    var body: some View {
        if let folder = model.currentFolder {
            let m = model.metrics
            let target = model.folderPanelFrame(folder)
            let iconCenter = controller.iconCenter(itemID: LayoutItem.folder(folder).id, source: .grid)
                ?? CGPoint(x: target.midX, y: target.midY)
            let body = FolderGlyphGeometry.body(m.iconSize)
            let source = CGRect(x: iconCenter.x - body / 2, y: iconCenter.y - body / 2,
                                width: body, height: body)
            let dragOutside = model.drag?.outsideFolder ?? false

            ZStack {
                // Clic fuera del panel → cerrar
                Color.black.opacity(model.folderOpen ? 0.18 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { model.backgroundTapped() }

                FolderPanel(model: model, controller: controller, folder: folder,
                            metrics: FolderMetrics(grid: m, appCount: folder.apps.count))
                    .modifier(MorphFrame(progress: model.folderOpen ? 1 : 0, from: source, to: target,
                                         fromRadius: FolderGlyphGeometry.radius(m.iconSize), toRadius: 36,
                                         glass: model.settings.glass))
                    .opacity(dragOutside ? 0.25 : 1)
            }
            .frame(width: m.size.width, height: m.size.height)
        }
    }
}

/// Interpola entre el marco del icono y el del panel. Al ser Animatable, SwiftUI llama
/// a `body` en cada cuadro de la animación con un `progress` intermedio.
struct MorphFrame: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect
    let to: CGRect
    let fromRadius: CGFloat
    let toRadius: CGFloat
    let glass: Glass

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = progress
        let rect = CGRect(x: lerp(from.minX, to.minX, p), y: lerp(from.minY, to.minY, p),
                          width: lerp(from.width, to.width, p), height: lerp(from.height, to.height, p))
        let radius = lerp(fromRadius, toRadius, p)
        let scale = min(rect.width / max(to.width, 1), rect.height / max(to.height, 1))
        let contentOpacity = max(0, min(1, (p - 0.35) / 0.65))

        ZStack {
            Color.clear
                .frame(width: rect.width, height: rect.height)
                .glassEffect(glass, in: .rect(cornerRadius: radius, style: .continuous))
                .position(x: rect.midX, y: rect.midY)

            content
                .frame(width: to.width, height: to.height)
                .scaleEffect(scale)
                .opacity(contentOpacity)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(p > 0.9)
        }
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
}

struct FolderPanel: View {
    let model: LaunchpadModel
    let controller: DragController
    let folder: Folder
    let metrics: FolderMetrics

    @State private var name: String = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        let fm = metrics
        let pages = fm.pageCount(apps: folder.apps.count)
        let gridHeight = fm.panelSize.height - fm.titleHeight

        VStack(spacing: 0) {
            TextField("Nombre", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 22, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .focused($nameFocused)
                .onSubmit { commitName(); nameFocused = false }
                .padding(.horizontal, 48)
                .frame(height: fm.titleHeight)

            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: fm.panelSize.width * CGFloat(pages), height: gridHeight)
                    .allowsHitTesting(false)
                ForEach(Array(folder.apps.enumerated()), id: \.element) { idx, appID in
                    let c = fm.center(slot: idx)
                    GridCell(item: .app(appID), source: .folder(folder.id), model: model, controller: controller,
                             iconSize: fm.iconSize, labelWidth: fm.cell.width * 0.92)
                        .position(x: c.x, y: c.y - fm.titleHeight)
                }
            }
            .modifier(PagerOffset(pager: model.folderPager, width: fm.panelSize.width))
            .frame(width: fm.panelSize.width, height: gridHeight, alignment: .topLeading)
            .clipped()
            .overlay(alignment: .bottom) {
                if pages > 1 {
                    HStack(spacing: 8) {
                        ForEach(0 ..< pages, id: \.self) { i in
                            Circle()
                                .fill(.white.opacity(i == model.folderPager.page ? 1 : 0.35))
                                .frame(width: 6, height: 6)
                                .onTapGesture { model.folderPager.go(to: i) }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .frame(width: fm.panelSize.width, height: fm.panelSize.height, alignment: .top)
        .onAppear {
            name = CategoryNames.display(folder.name)
            model.folderPager.pageCount = pages
            if model.renameOnOpen {
                model.renameOnOpen = false
                // tras la transformación del icono en panel
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { nameFocused = true }
            }
        }
        .onChange(of: folder.apps.count) { model.folderPager.pageCount = pages }
        .onChange(of: nameFocused) { _, focused in
            model.isRenaming = focused
            if !focused { commitName() }
        }
    }

    private func commitName() {
        if name != CategoryNames.display(folder.name) { model.renameFolder(folder.id, to: name) }
    }
}
