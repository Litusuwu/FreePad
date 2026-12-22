import CoreGraphics
import SwiftUI

/// Geometría de la cuadrícula: dónde va cada casilla y qué casilla hay bajo un punto.
/// Pura y barata: se recalcula cuando cambia el tamaño de la pantalla o filas/columnas.
struct GridMetrics: Equatable {
    var size: CGSize
    var rows: Int
    var columns: Int
    /// Zonas reservadas: barra de menús y buscador arriba, Dock y puntos abajo.
    var topInset: CGFloat
    var bottomInset: CGFloat
    /// El Dock a la izquierda o a la derecha desplaza la cuadrícula hacia el otro lado.
    var dock: DockInsets

    init(size: CGSize, rows: Int, columns: Int, menuBarHeight: CGFloat = 0, dock: DockInsets = .zero) {
        self.size = size
        self.rows = max(rows, 1)
        self.columns = max(columns, 1)
        self.dock = dock
        self.topInset = menuBarHeight + max(70, size.height * 0.10)
        self.bottomInset = dock.bottom + max(56, size.height * 0.08)
    }

    var capacity: Int { rows * columns }

    var sideInset: CGFloat { max(40, (size.width - dock.left - dock.right) * 0.09) }

    var gridRect: CGRect {
        CGRect(x: dock.left + sideInset, y: topInset,
               width: max(size.width - dock.left - dock.right - sideInset * 2, 100),
               height: max(size.height - topInset - bottomInset, 100))
    }

    var cellSize: CGSize {
        CGSize(width: gridRect.width / CGFloat(columns), height: gridRect.height / CGFloat(rows))
    }

    var iconSize: CGFloat {
        floor(min(cellSize.width * 0.58, (cellSize.height - 26) * 0.80, 132))
    }

    var labelWidth: CGFloat { cellSize.width * 0.92 }

    /// Centro de una casilla dentro de una página (coordenadas de pantalla).
    func center(slot: Int) -> CGPoint {
        let col = slot % columns, row = slot / columns
        return CGPoint(x: gridRect.minX + (CGFloat(col) + 0.5) * cellSize.width,
                       y: gridRect.minY + (CGFloat(row) + 0.5) * cellSize.height)
    }

    /// Centro del icono (el texto va debajo, así que el icono sube un poco).
    func iconCenter(slot: Int) -> CGPoint {
        let c = center(slot: slot)
        return CGPoint(x: c.x, y: c.y - 10)
    }

    /// Centro de una casilla en la tira de páginas (página × ancho).
    func center(page: Int, slot: Int) -> CGPoint {
        let c = center(slot: slot)
        return CGPoint(x: c.x + CGFloat(page) * size.width, y: c.y)
    }

    /// Casilla más cercana a un punto de la pantalla (siempre válida, se limita a la cuadrícula).
    func slot(at p: CGPoint) -> Int {
        let col = Int(((p.x - gridRect.minX) / cellSize.width).rounded(.down))
        let row = Int(((p.y - gridRect.minY) / cellSize.height).rounded(.down))
        let c = max(0, min(columns - 1, col)), r = max(0, min(rows - 1, row))
        return r * columns + c
    }

    /// ¿El punto está casi encima del icono de esa casilla? (para crear carpetas)
    func isOverIcon(_ p: CGPoint, slot: Int) -> Bool {
        let c = iconCenter(slot: slot)
        return hypot(p.x - c.x, p.y - c.y) < iconSize * 0.42
    }
}

/// Geometría de la cuadrícula dentro de una carpeta abierta.
struct FolderMetrics: Equatable {
    var columns: Int
    var rows: Int
    var usedColumns: Int
    var cell: CGSize
    var iconSize: CGFloat
    var panelSize: CGSize
    var titleHeight: CGFloat = 64
    var padding: CGFloat = 28

    init(grid: GridMetrics, appCount: Int) {
        cell = grid.cellSize
        iconSize = grid.iconSize
        let fit = max(3, Int((grid.size.width - 60 - padding * 2) / max(cell.width, 1)))
        columns = min(min(max(grid.columns - 1, 4), 7), fit)
        rows = 3
        usedColumns = min(columns, max(appCount, 1))
        let usedRows = min(rows, Int(ceil(Double(max(appCount, 1)) / Double(columns))))
        let width = CGFloat(max(usedColumns, 3)) * cell.width + padding * 2
        let height = titleHeight + CGFloat(usedRows) * cell.height + padding
        panelSize = CGSize(width: width, height: min(height, grid.size.height - 80))
    }

    var capacity: Int { columns * rows }

    private var startX: CGFloat { (panelSize.width - CGFloat(usedColumns) * cell.width) / 2 }

    /// Centro de la casilla en la tira de páginas del panel (origen arriba a la izquierda del panel).
    func center(slot: Int) -> CGPoint {
        let page = slot / capacity
        let local = slot % capacity
        let col = local % columns, row = local / columns
        return CGPoint(x: startX + (CGFloat(col) + 0.5) * cell.width + CGFloat(page) * panelSize.width,
                       y: titleHeight + (CGFloat(row) + 0.5) * cell.height)
    }

    /// Casilla bajo un punto local del panel en la página visible.
    func slot(at local: CGPoint, page: Int) -> Int {
        let col = max(0, min(usedColumns - 1, Int(((local.x - startX) / cell.width).rounded(.down))))
        let row = max(0, min(rows - 1, Int(((local.y - titleHeight) / cell.height).rounded(.down))))
        return page * capacity + row * columns + col
    }

    func pageCount(apps: Int) -> Int { max(1, Int(ceil(Double(apps) / Double(capacity)))) }
}
