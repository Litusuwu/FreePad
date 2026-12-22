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

    var body: some View {
        // El fondo completo, alineado arriba y recortado a la altura de la franja
        BackdropFill(model: model)
            .frame(width: model.screenSize.width, height: model.screenSize.height)
            .frame(width: model.screenSize.width, height: model.menuBarCoverHeight, alignment: .top)
            .clipped()
            .opacity(model.presented ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture { model.backgroundTapped() }
            .ignoresSafeArea()
            .environment(\.colorScheme, .dark)
    }
}
