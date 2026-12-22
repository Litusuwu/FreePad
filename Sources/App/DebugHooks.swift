import AppKit
import SwiftUI

/// Órdenes de depuración para ver animaciones sin ratón (capturas desde la terminal).
/// Solo con el registro de depuración activado (defaults write io.github.litusuwu.FreePad debugLog -bool true).
/// Se envían como notificación distribuida "io.github.litusuwu.freepad.debug" con la orden en `object`:
///   show · hide · edit · done · page <n> · search <texto> · folder <casilla> · syspinch off|restore|status · drag <desde> <hasta> <segundos> <espera> (casillas de la página visible)
@MainActor
final class DebugHooks {
    private let overlay: OverlayController
    private let model: LaunchpadModel
    private let drag: DragController
    private var observer: Any?

    init?(overlay: OverlayController, model: LaunchpadModel, drag: DragController) {
        guard DebugLog.enabled else { return nil }
        self.overlay = overlay
        self.model = model
        self.drag = drag
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("io.github.litusuwu.freepad.debug"), object: nil, queue: .main
        ) { [weak self] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.run(command) }
        }
    }

    private func run(_ command: String) {
        DebugLog.write("debug command: \(command)")
        let parts = command.split(separator: " ").map(String.init)
        switch parts.first {
        case "show": overlay.show()
        case "hide": overlay.dismiss()
        case "edit": withAnimation(model.springAnimation) { model.isEditing = true }
        case "done": withAnimation(model.springAnimation) { model.isEditing = false }
        case "page" where parts.count >= 2: model.pager.jump(to: Int(parts[1]) ?? 0)
        case "go" where parts.count >= 2: model.pager.go(to: Int(parts[1]) ?? 0)
        case "syspinch" where parts.count >= 2:
            if parts[1] == "off" { SystemPinchGesture.disable() }
            if parts[1] == "restore" { SystemPinchGesture.restore() }
            DebugLog.write("syspinch enabled=\(SystemPinchGesture.isEnabled) owned=\(SystemPinchGesture.wasDisabledByFreePad)")
        case "search": model.query = parts.dropFirst().joined(separator: " ")
        case "folder" where parts.count >= 2:
            let page = model.pager.page
            guard let slot = Int(parts[1]), model.layout.pages.indices.contains(page),
                  model.layout.pages[page].indices.contains(slot),
                  case .folder(let f) = model.layout.pages[page][slot] else { return }
            model.openFolder(f.id)
        case "drag" where parts.count >= 5:
            guard let from = Int(parts[1]), let to = Int(parts[2]),
                  let seconds = Double(parts[3]), let hold = Double(parts[4]) else { return }
            scriptedDrag(from: from, to: to, seconds: seconds, hold: hold)
        default: break
        }
    }

    /// Arrastra el icono de la casilla `from` hasta el centro de la casilla `to`, espera `hold` s y suelta.
    private func scriptedDrag(from: Int, to: Int, seconds: Double, hold: Double) {
        let m = model.metrics
        let page = model.pager.page
        guard model.layout.pages.indices.contains(page), from < model.layout.pages[page].count else { return }
        let itemID = model.layout.pages[page][from].id
        let start = m.iconCenter(slot: from)
        let end = m.iconCenter(slot: to)
        let steps = max(2, Int(seconds * 60))
        for i in 0 ... steps {
            let t = Double(i) / Double(steps)
            let e = t * t * (3 - 2 * t)
            let p = CGPoint(x: start.x + (end.x - start.x) * e, y: start.y + (end.y - start.y) * e)
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds * t) { [weak self] in
                self?.drag.changed(itemID: itemID, source: .grid, start: start, location: p)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + hold) { [weak self] in
            self?.drag.ended(itemID: itemID, source: .grid, location: end)
        }
    }
}
