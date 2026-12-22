import AppKit

/// Vista raíz de la ventana: contiene la vista SwiftUI y recibe los arrastres del sistema.
/// Cuando un icono se arrastra hacia el Dock, el arrastre pasa a ser un arrastre real de macOS
/// (para que el Dock lo acepte con su animación). Si el icono vuelve sobre FreePad,
/// esta vista sigue recibiendo su posición y la reordenación continúa como si nada.
/// Coordenadas con origen arriba a la izquierda, igual que el espacio "root" de SwiftUI.
final class DropContainerView: NSView {
    static let itemType = NSPasteboard.PasteboardType("io.github.litusuwu.freepad.item")

    var onMove: ((CGPoint) -> Void)?
    var onDrop: ((CGPoint) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([Self.itemType])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func accepts(_ info: NSDraggingInfo) -> Bool {
        info.draggingPasteboard.types?.contains(Self.itemType) == true
    }

    private func point(_ info: NSDraggingInfo) -> CGPoint {
        convert(info.draggingLocation, from: nil)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        onMove?(point(sender))
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        onMove?(point(sender))
        return .move
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts(sender) else { return false }
        return onDrop?(point(sender)) ?? false
    }
}

/// Origen del arrastre del sistema. Fuera de FreePad solo ofrece "copiar/enlazar":
/// el Dock lo acepta (añade la app), pero la Papelera no (no se borra una app por accidente)
/// y el Finder nunca podría mover la app de su sitio.
final class SystemDragSource: NSObject, NSDraggingSource {
    var onEnded: ((NSDragOperation, NSPoint) -> Void)?

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : [.copy, .link]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onEnded?(operation, screenPoint)
    }
}
