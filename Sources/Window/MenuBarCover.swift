import AppKit
import SwiftUI

/// Franja que tapa la barra de menús mientras FreePad está abierto.
/// La barra de menús está por encima del Dock, así que la ventana principal (bajo el Dock)
/// no puede taparla: esta franja va por encima y pinta la misma parte del fondo desenfocado,
/// así no se nota la unión. El Dock sigue visible, como en el original.
final class MenuBarCoverPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct MenuBarCoverView: View {
    let model: LaunchpadModel

    /// La franja baja un poco más que la barra y se funde con la ventana principal en ese tramo,
    /// para que no se vea un corte recto.
    static let feather: CGFloat = 14

    /// La barra de menús de macOS 26 oscurece un poco lo que hay detrás (≈ 5,6 %, medido en capturas),
    /// así que su desenfoque sale más oscuro que el de la ventana principal. En la franja se usa
    /// menos velo negro para compensarlo.
    private static let menuBarShade: Double = 0.944

    var body: some View {
        let bar = model.menuBarCoverHeight
        let total = bar + Self.feather
        let solid = total > 0 ? bar / total : 1
        let live = model.settings.liveBackdrop || model.backdrop == nil

        ZStack(alignment: .top) {
            if live {
                // Desenfoque propio de lo que hay bajo la franja: en el tramo de fundido es la propia
                // ventana principal (ya velada), así que el velo se desvanece hacia abajo.
                BehindWindowBlur()
                let mainVeil = model.settings.liveBackdrop ? 0.10 : 0.16
                let veil = max(0, 1 - (1 - mainVeil) / Self.menuBarShade)
                LinearGradient(stops: [.init(color: .black.opacity(veil), location: 0),
                                       .init(color: .black.opacity(veil), location: solid),
                                       .init(color: .black.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                // Fondo de pantalla desenfocado: la misma imagen que la ventana principal, alineada arriba
                BackdropFill(model: model)
                    .frame(width: model.screenSize.width, height: model.screenSize.height)
                    .frame(width: model.screenSize.width, height: total, alignment: .top)
                    .clipped()
            }
        }
        .frame(width: model.screenSize.width, height: total)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                     .init(color: .black, location: solid),
                                     .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .opacity(model.presented ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { model.backgroundTapped() }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}
