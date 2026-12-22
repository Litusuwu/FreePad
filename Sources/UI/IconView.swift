import SwiftUI

/// Icono + nombre. Puramente visual (sin estado), barato de redibujar.
struct AppIconTile: View {
    let name: String
    let icon: CGImage?
    let iconSize: CGFloat
    let labelWidth: CGFloat
    var showsLabel = true

    var body: some View {
        VStack(spacing: 5) {
            IconImage(icon: icon, size: iconSize)
            if showsLabel {
                TileLabel(text: name, width: labelWidth)
            }
        }
    }
}

struct IconImage: View {
    let icon: CGImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let icon {
                Image(decorative: icon, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
            } else {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .fill(.white.opacity(0.10))
            }
        }
        .frame(width: size, height: size)
    }
}

struct TileLabel: View {
    let text: String
    let width: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: width, height: 15)
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }
}

/// Icono de carpeta: cuadrado de vidrio con una mini-cuadrícula de 3×3.
struct FolderTile: View {
    let folder: Folder
    let icons: [String: CGImage]
    let iconSize: CGFloat
    let labelWidth: CGFloat
    let glass: Glass
    var glassVisible = true
    var showsLabel = true

    var body: some View {
        VStack(spacing: 5) {
            FolderGlyph(apps: Array(folder.apps.prefix(9)), icons: icons, size: iconSize, glass: glass, glassVisible: glassVisible)
            if showsLabel {
                TileLabel(text: CategoryNames.display(folder.name), width: labelWidth)
            }
        }
    }
}

/// Geometría de la mini-cuadrícula 3×3 del icono de carpeta (la usan el icono y las animaciones).
enum FolderGlyphGeometry {
    /// Los iconos de macOS llevan un margen transparente: su cuerpo visible ocupa ~81% del
    /// marco (824/1024 en la plantilla de Apple). El vidrio de la carpeta mide eso, no el marco.
    static let bodyScale: CGFloat = 0.81
    /// Esquina del cuerpo del icono (proporción de la plantilla de macOS).
    static let cornerScale: CGFloat = 0.225
    /// Cada mini-icono (con su propio margen) respecto del marco del icono.
    static let miniScale: CGFloat = bodyScale * 0.28
    static let gapScale: CGFloat = bodyScale * 0.012

    static func body(_ size: CGFloat) -> CGFloat { size * bodyScale }
    static func radius(_ size: CGFloat) -> CGFloat { body(size) * cornerScale }

    /// Desplazamiento del centro de la mini-casilla respecto del centro del icono.
    static func offset(slot: Int, size: CGFloat) -> CGSize {
        let step = size * (miniScale + gapScale)
        let col = CGFloat(min(slot, 8) % 3), row = CGFloat(min(slot, 8) / 3)
        return CGSize(width: (col - 1) * step, height: (row - 1) * step)
    }

    /// Esquina superior izquierda del cuerpo del icono, desde la esquina del marco.
    static func bodyInset(_ size: CGFloat) -> CGFloat { size * (1 - bodyScale) / 2 }
}

/// Casilla de la cuadrícula: app, app que se está convirtiendo en carpeta y carpeta son la
/// MISMA vista. Así, al soltar una app sobre otra, nada se sustituye: el icono de la app ya es
/// la primera miniatura, el vidrio ya está y la casilla se desliza a su sitio sin saltos.
struct GridTile: View {
    let name: String
    /// Una app, o las de la carpeta (en orden).
    let apps: [String]
    let icons: [String: CGImage]
    let iconSize: CGFloat
    let labelWidth: CGFloat
    let glass: Glass
    var isFolder = false
    /// Hay otra app encima, a punto de formar carpeta.
    var forming = false
    /// Falso mientras la carpeta está abierta (su vidrio se ha convertido en el panel).
    var glassVisible = true

    var body: some View {
        let mini = isFolder || forming
        let body = FolderGlyphGeometry.body(iconSize)
        VStack(spacing: 5) {
            ZStack {
                if mini {
                    Color.clear
                        .frame(width: body, height: body)
                        .glassEffect(glassVisible ? glass : .identity,
                                     in: .rect(cornerRadius: FolderGlyphGeometry.radius(iconSize), style: .continuous))
                        .glassEffectTransition(.identity)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                if forming && !isFolder {
                    let m = iconSize * FolderGlyphGeometry.miniScale
                    RoundedRectangle(cornerRadius: m * 0.225, style: .continuous)
                        .fill(.white.opacity(0.22))
                        .frame(width: m * 0.81, height: m * 0.81)
                        .offset(FolderGlyphGeometry.offset(slot: 1, size: iconSize))
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
                ForEach(Array(apps.prefix(9).enumerated()), id: \.element) { i, id in
                    IconImage(icon: icons[id], size: iconSize)
                        .scaleEffect(mini ? FolderGlyphGeometry.miniScale : 1)
                        .offset(mini ? FolderGlyphGeometry.offset(slot: i, size: iconSize) : .zero)
                }
                .opacity(glassVisible ? 1 : 0)
            }
            .frame(width: iconSize, height: iconSize)
            // La carpeta en formación crece: su vidrio y la miniatura asoman bajo el icono arrastrado
            .scaleEffect(forming && !isFolder ? 1.22 : 1)
            TileLabel(text: name, width: labelWidth)
        }
    }
}

/// Una app sobre la que se está soltando otra: la carpeta se va formando en vivo.
/// El vidrio crece detrás, la app se encoge a su mini-casilla y la siguiente casilla espera a la nueva.
struct FormingFolderTile: View {
    let name: String
    let icon: CGImage?
    let iconSize: CGFloat
    let labelWidth: CGFloat
    let glass: Glass
    let forming: Bool

    var body: some View {
        let mini = iconSize * FolderGlyphGeometry.miniScale
        VStack(spacing: 5) {
            ZStack {
                // Solo existe mientras se forma: más de 100 casillas con vidrio oculto costarían
                if forming {
                    let body = FolderGlyphGeometry.body(iconSize)
                    Color.clear
                        .frame(width: body, height: body)
                        .glassEffect(glass, in: .rect(cornerRadius: FolderGlyphGeometry.radius(iconSize), style: .continuous))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    RoundedRectangle(cornerRadius: mini * 0.225, style: .continuous)
                        .fill(.white.opacity(0.22))
                        .frame(width: mini, height: mini)
                        .offset(FolderGlyphGeometry.offset(slot: 1, size: iconSize))
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
                IconImage(icon: icon, size: iconSize)
                    .scaleEffect(forming ? FolderGlyphGeometry.miniScale : 1)
                    .offset(forming ? FolderGlyphGeometry.offset(slot: 0, size: iconSize) : .zero)
            }
            .frame(width: iconSize, height: iconSize)
            TileLabel(text: name, width: labelWidth)
        }
    }
}

struct FolderGlyph: View {
    let apps: [String]
    let icons: [String: CGImage]
    let size: CGFloat
    let glass: Glass
    var glassVisible = true

    var body: some View {
        let mini = size * FolderGlyphGeometry.miniScale
        let gap = size * FolderGlyphGeometry.gapScale
        VStack(spacing: gap) {
            ForEach(0 ..< 3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0 ..< 3, id: \.self) { col in
                        let i = row * 3 + col
                        if i < apps.count {
                            IconImage(icon: icons[apps[i]], size: mini)
                        } else {
                            Color.clear.frame(width: mini, height: mini)
                        }
                    }
                }
            }
        }
        .frame(width: FolderGlyphGeometry.body(size), height: FolderGlyphGeometry.body(size))
        .opacity(glassVisible ? 1 : 0)
        .glassEffect(glassVisible ? glass : .identity,
                     in: .rect(cornerRadius: FolderGlyphGeometry.radius(size), style: .continuous))
        // Una carpeta recién creada sustituye a la que ya se estaba formando: sin "materializar"
        .glassEffectTransition(.identity)
        .frame(width: size, height: size)
    }
}

/// Botón ✕ de vidrio del modo edición.
struct DeleteBadge: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        // El vidrio no sigue un fundido (aparecía la ✕ sola y el círculo de golpe después):
        // sin "materializar", y entra con un pequeño rebote de escala, como en el original
        .glassEffectTransition(.identity)
        .transition(.scale(scale: 0.3).animation(.spring(response: 0.28, dampingFraction: 0.62)))
    }
}

/// Temblor del modo edición. Cada icono con su propio ritmo para que no se muevan al unísono.
struct Jiggle: ViewModifier {
    let active: Bool
    let seed: Int

    func body(content: Content) -> some View {
        // Antes con keyframeAnimator: daba un tirón al aparecer cada icono y se cortaba en seco
        // al salir del modo edición. phaseAnimator oscila mientras está activo y, al
        // desactivarse, vuelve suave a 0.
        let amp = 1.7 + Double(abs(seed) % 7) * 0.08
        let beat = 0.13 + Double(abs(seed / 7) % 5) * 0.008
        let phases: [Double] = active ? (seed % 2 == 0 ? [-1, 1] : [1, -1]) : [0]
        content.phaseAnimator(phases) { view, phase in
            view.rotationEffect(.degrees(phase * amp))
        } animation: { _ in
            active ? .easeInOut(duration: beat) : .easeOut(duration: 0.15)
        }
    }
}
