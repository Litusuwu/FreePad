import SwiftUI
import AppKit

struct RootView: View {
    let model: LaunchpadModel
    let controller: DragController
    @Namespace private var glassNamespace

    var body: some View {
        let m = model.metrics
        ZStack {
            BackdropView(model: model)

            // Cuadrícula o resultados: zoom + fundido al entrar y salir, como el original
            ZStack {
                if model.query.isEmpty {
                    PagesStrip(model: model, controller: controller)
                        .transition(.opacity)
                } else {
                    SearchResultsView(model: model)
                        .transition(.opacity)
                }
            }
            .frame(width: m.size.width, height: m.size.height, alignment: .topLeading)
            .scaleEffect(model.presented ? (model.folderOpen ? 0.965 : 1) : 1.07)
            .opacity(model.presented ? (model.folderOpen ? 0.35 : 1) : 0)
            .allowsHitTesting(!model.folderOpen)

            topBar
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, model.menuBarHeight + 24)
                .padding(.leading, model.dock.left)
                .padding(.trailing, model.dock.right)
                .opacity(model.presented && !model.folderOpen ? 1 : 0)
                .offset(y: model.presented ? 0 : -12)

            PageDots(pager: model.pager, count: model.layout.pageCount, glass: model.settings.glass)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                // Centrados en la cuadrícula y por encima del Dock, sea cual sea su tamaño
                .padding(.bottom, model.dock.bottom + max(18, (m.bottomInset - model.dock.bottom) * 0.35))
                .padding(.leading, model.dock.left)
                .padding(.trailing, model.dock.right)
                .opacity(model.presented && model.query.isEmpty && !model.folderOpen ? 1 : 0)

            FolderOverlay(model: model, controller: controller)

            DragOverlay(model: model)
        }
        .frame(width: m.size.width, height: m.size.height)
        .coordinateSpace(.named("root"))
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    /// Buscador de vidrio. En modo edición, el botón "Listo" sale del buscador
    /// con la transformación de Liquid Glass (GlassEffectContainer + glassEffectID).
    private var topBar: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 14) {
                SearchField(model: model)
                    .glassEffectID("search", in: glassNamespace)
                if model.isEditing && model.query.isEmpty {
                    Button {
                        withAnimation(model.springAnimation) { model.isEditing = false }
                    } label: {
                        Text("Listo")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.28), radius: 2, y: 0.5)
                            .padding(.horizontal, 18)
                            .frame(height: SearchField.height)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(SearchField.glass(model.settings), in: .capsule)
                    .overlay(GlassRim().allowsHitTesting(false))
                    .glassEffectID("done", in: glassNamespace)
                }
            }
        }
    }
}

// MARK: - Buscador

struct SearchField: View {
    let model: LaunchpadModel

    static let height: CGFloat = 38

    /// Vidrio transparente (refracta lo que hay detrás) en vez del regular,
    /// que en modo oscuro queda como una pastilla gris casi opaca.
    static func glass(_ settings: AppSettings) -> Glass {
        var g: Glass = .clear
        // Oscurecido leve: el vidrio claro sobre fondos claros deja el texto
        // blanco sin contraste.
        g = g.tint(settings.tint.color?.opacity(0.32) ?? .black.opacity(0.16))
        return g.interactive()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            ZStack(alignment: .leading) {
                if model.query.isEmpty {
                    Text("Buscar").foregroundStyle(.white.opacity(0.62))
                } else {
                    HStack(spacing: 1) {
                        Text(model.query)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .background {
                                if model.querySelected {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color.accentColor.opacity(0.45))
                                        .padding(.horizontal, -2)
                                }
                            }
                        if !model.querySelected { Caret() }
                    }
                }
            }
            Spacer(minLength: 0)
            if !model.query.isEmpty {
                Button { model.query = ""; model.querySelected = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .font(.system(size: 15, weight: .medium))
        .shadow(color: .black.opacity(0.28), radius: 2, y: 0.5)
        .padding(.horizontal, 14)
        .frame(width: model.query.isEmpty ? 300 : 340, height: Self.height)
        .glassEffect(Self.glass(model.settings), in: .capsule)
        .overlay(GlassRim().allowsHitTesting(false))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .animation(.spring(response: 0.35, dampingFraction: 0.78), value: model.query.isEmpty)
    }
}

/// Borde especular: luz arriba, rebote tenue abajo, como el vidrio de macOS 26.
struct GlassRim: View {
    var body: some View {
        Capsule()
            .strokeBorder(
                LinearGradient(stops: [
                    .init(color: .white.opacity(0.55), location: 0),
                    .init(color: .white.opacity(0.08), location: 0.45),
                    .init(color: .white.opacity(0.04), location: 0.6),
                    .init(color: .white.opacity(0.22), location: 1),
                ], startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
            .blendMode(.plusLighter)
    }
}

private struct Caret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { context in
            let on = Int(context.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.accentColor)
                .frame(width: 2, height: 16)
                .opacity(on ? 1 : 0)
        }
    }
}

// MARK: - Puntos de página

struct PageDots: View {
    let pager: PagerPhysics
    let count: Int
    let glass: Glass

    private let dot: CGFloat = 7
    private let spacing: CGFloat = 10

    var body: some View {
        if count > 1 {
            HStack(spacing: spacing) {
                ForEach(0 ..< count, id: \.self) { i in
                    Circle()
                        .fill(.white.opacity(0.32))
                        .frame(width: dot, height: dot)
                        .padding(4)
                        .contentShape(Rectangle())
                        .onTapGesture { pager.go(to: i) }
                        .padding(-4)
                }
            }
            .overlay(alignment: .leading) {
                ActiveDot(pager: pager, step: dot + spacing, size: dot, count: count)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .glassEffect(glass, in: .capsule)
        }
    }
}

/// El punto activo sigue al dedo en tiempo real mientras deslizas.
private struct ActiveDot: View {
    let pager: PagerPhysics
    let step: CGFloat
    let size: CGFloat
    let count: Int

    var body: some View {
        let x = max(0, min(CGFloat(count - 1), pager.offset)) * step
        Circle()
            .fill(.white)
            .frame(width: size, height: size)
            .shadow(color: .white.opacity(0.6), radius: 3)
            .offset(x: x)
    }
}

// MARK: - Fondo

/// Fondo de pantalla desenfocado (o desenfoque del sistema si no se pudo leer).
struct BackdropFill: View {
    let model: LaunchpadModel

    var body: some View {
        ZStack {
            if !model.settings.liveBackdrop, let img = model.backdrop {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                // Desenfoque en vivo de lo que hay detrás (ventanas y escritorio)
                BehindWindowBlur()
            }
            Color.black.opacity(model.settings.liveBackdrop ? 0.10 : 0.16)
        }
        .frame(width: model.screenSize.width, height: model.screenSize.height)
        .clipped()
    }
}

struct BackdropView: View {
    let model: LaunchpadModel

    var body: some View {
        BackdropFill(model: model)
        .opacity(model.presented ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { model.backgroundTapped() }
        .contextMenu {
            Button(model.isEditing ? String(localized: "Terminar edición") : String(localized: "Editar disposición")) {
                withAnimation(model.springAnimation) { model.isEditing.toggle() }
            }
            Button("Ajustes…") { model.onShowSettings?() }
            Divider()
            Button("Salir de FreePad") { model.onQuit?() }
        }
    }
}

/// Si no se puede leer el fondo de pantalla (p. ej. fondos dinámicos de vídeo),
/// se desenfoca lo que hay detrás de la ventana.
struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = SystemAppearanceEffectView()
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Capa de arrastre

struct DragOverlay: View {
    let model: LaunchpadModel

    var body: some View {
        if let session = model.drag, !session.handedOff {
            DraggedIcon(session: session, model: model)
                .allowsHitTesting(false)
        }
    }
}

private struct DraggedIcon: View {
    let session: DragSession
    let model: LaunchpadModel

    var body: some View {
        let m = model.metrics
        let center = session.iconCenter
        Group {
            if let item = model.layout.item(session.itemID) ?? folderApp {
                switch item {
                case .app(let id):
                    AppIconTile(name: model.apps[id]?.name ?? "", icon: model.icons[id],
                                iconSize: m.iconSize, labelWidth: m.labelWidth, showsLabel: showsLabel)
                case .folder(let f):
                    FolderTile(folder: f, icons: model.icons, iconSize: m.iconSize,
                               labelWidth: m.labelWidth, glass: model.settings.glass, showsLabel: showsLabel)
                }
            }
        }
        .background {
            if isFolder {
                let body = FolderGlyphGeometry.body(m.iconSize)
                RoundedRectangle(cornerRadius: FolderGlyphGeometry.radius(m.iconSize), style: .continuous)
                    .fill(.black.opacity(session.lifted ? 0.4 : 0))
                    .frame(width: body, height: body)
                    .blur(radius: 14)
                    .offset(y: 10)
                    .offset(y: showsLabel ? -10 : 0)
            }
        }
        // Sobre otra app se encoge un poco (va a entrar); al soltar, entra en su mini-casilla
        .scaleEffect(session.mergingIntoFolder ? FolderGlyphGeometry.miniScale
                     : (session.folderTargetID != nil ? 0.8 : (session.lifted ? 1.12 : 1)))
        .opacity(session.folderTargetID != nil && !session.mergingIntoFolder ? 0.88 : 1)
        .shadow(color: .black.opacity(session.lifted && !isFolder ? 0.35 : 0), radius: 16, y: 10)
        .position(x: center.x, y: center.y + (showsLabel ? 10 : 0))
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: session.folderTargetID)
    }

    private var showsLabel: Bool { !session.lifted && !session.mergingIntoFolder }
    private var isFolder: Bool { session.itemID.hasPrefix("folder:") }

    /// Una app arrastrada desde una carpeta no está en la cuadrícula principal.
    private var folderApp: LayoutItem? {
        session.itemID.hasPrefix("app:") ? .app(String(session.itemID.dropFirst(4))) : nil
    }
}

/// Sigue la apariencia del sistema (clara u oscura) aunque la vista SwiftUI fuerce el modo oscuro.
final class SystemAppearanceEffectView: NSVisualEffectView {
    private var observation: NSKeyValueObservation?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        appearance = NSApp.effectiveAppearance
        observation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] app, _ in
            DispatchQueue.main.async { self?.appearance = app.effectiveAppearance }
        }
    }
}
