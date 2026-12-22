import Foundation

// MARK: - Datos de disposición (puros, sin UI: se prueban en LayoutEngineTests)

struct Folder: Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var apps: [String]          // IDs de app en orden
}

enum LayoutItem: Codable, Hashable, Sendable, Identifiable {
    case app(String)
    case folder(Folder)

    var id: String {
        switch self {
        case .app(let appID): return "app:" + appID
        case .folder(let folder): return "folder:" + folder.id.uuidString
        }
    }

    var appID: String? {
        if case .app(let id) = self { return id }
        return nil
    }

    var folder: Folder? {
        if case .folder(let f) = self { return f }
        return nil
    }

    /// Todas las apps que contiene (1 si es app, N si es carpeta).
    var containedApps: [String] {
        switch self {
        case .app(let id): return [id]
        case .folder(let f): return f.apps
        }
    }
}

struct Layout: Codable, Equatable, Sendable {
    var version: Int = 1
    var pages: [[LayoutItem]]

    init(pages: [[LayoutItem]] = [[]]) {
        self.pages = pages.isEmpty ? [[]] : pages
    }

    var pageCount: Int { max(pages.count, 1) }

    var allAppIDs: Set<String> {
        Set(pages.flatMap { $0.flatMap(\.containedApps) })
    }

    func position(of itemID: String) -> (page: Int, index: Int)? {
        for (p, page) in pages.enumerated() {
            if let i = page.firstIndex(where: { $0.id == itemID }) { return (p, i) }
        }
        return nil
    }

    func item(_ itemID: String) -> LayoutItem? {
        guard let pos = position(of: itemID) else { return nil }
        return pages[pos.page][pos.index]
    }

    func folder(_ id: UUID) -> Folder? {
        for page in pages {
            for item in page { if let f = item.folder, f.id == id { return f } }
        }
        return nil
    }

    /// Carpeta que contiene la app, si la hay.
    func folderContaining(app appID: String) -> Folder? {
        for page in pages {
            for item in page { if let f = item.folder, f.apps.contains(appID) { return f } }
        }
        return nil
    }
}

// MARK: - Operaciones

enum LayoutEngine {

    /// Disposición inicial: apps del sistema primero, luego el resto en orden alfabético
    /// y una carpeta "Utilidades" con las utilidades del sistema (como el Launchpad original).
    static func defaultLayout(primary: [String], utilities: [String], capacity: Int) -> Layout {
        var items: [LayoutItem] = primary.map { .app($0) }
        if !utilities.isEmpty {
            items.append(.folder(Folder(id: UUID(), name: "Utilidades", apps: utilities)))
        }
        return Layout(pages: chunk(items, capacity: capacity))
    }

    /// Une la disposición guardada con las apps instaladas ahora mismo:
    /// quita las que ya no existen y añade las nuevas al final.
    static func merge(_ layout: Layout, installed: [String], capacity: Int) -> Layout {
        let installedSet = Set(installed)
        var pages: [[LayoutItem]] = layout.pages.map { page in
            page.compactMap { item -> LayoutItem? in
                switch item {
                case .app(let id):
                    return installedSet.contains(id) ? item : nil
                case .folder(var f):
                    f.apps.removeAll { !installedSet.contains($0) }
                    return f.apps.isEmpty ? nil : .folder(f)
                }
            }
        }
        // Quitar duplicados (por si el JSON se editó a mano)
        var seen = Set<String>()
        pages = pages.map { page in
            page.compactMap { item in
                switch item {
                case .app(let id):
                    return seen.insert(id).inserted ? item : nil
                case .folder(var f):
                    f.apps = f.apps.filter { seen.insert($0).inserted }
                    return f.apps.isEmpty ? nil : .folder(f)
                }
            }
        }
        let newApps = installed.filter { !seen.contains($0) }
        var result = Layout(pages: pages)
        for id in newApps {
            result = appendToEnd(result, .app(id), capacity: capacity)
        }
        return normalize(result, capacity: capacity)
    }

    /// Reparte de nuevo todos los elementos con otra capacidad (cambio de filas/columnas).
    static func reflow(_ layout: Layout, capacity: Int) -> Layout {
        Layout(pages: chunk(layout.pages.flatMap { $0 }, capacity: capacity))
    }

    /// Mueve un elemento a (página, índice). Si la página se llena, el sobrante pasa a la siguiente.
    static func move(_ layout: Layout, itemID: String, toPage page: Int, index: Int, capacity: Int) -> Layout {
        guard let from = layout.position(of: itemID) else { return layout }
        var pages = layout.pages
        let item = pages[from.page].remove(at: from.index)
        while pages.count <= page { pages.append([]) }
        let clamped = max(0, min(index, pages[page].count))
        pages[page].insert(item, at: clamped)
        return Layout(pages: cascade(pages, capacity: capacity, keepEmpty: true))
    }

    /// Suelta una app encima de otra (crea carpeta) o encima de una carpeta (la añade).
    static func combine(_ layout: Layout, dragged appID: String, onto targetID: String,
                        folderName: (String, String) -> String, capacity: Int) -> Layout {
        guard targetID != "app:" + appID,
              let target = layout.position(of: targetID),
              layout.position(of: "app:" + appID) != nil else { return layout }
        var pages = layout.pages
        let targetItem = pages[target.page][target.index]
        switch targetItem {
        case .app(let targetApp):
            let folder = Folder(id: UUID(), name: folderName(targetApp, appID), apps: [targetApp, appID])
            pages[target.page][target.index] = .folder(folder)
        case .folder(var f):
            f.apps.append(appID)
            pages[target.page][target.index] = .folder(f)
        }
        // quitar la app arrastrada de su sitio original
        if let from = Layout(pages: pages).position(of: "app:" + appID) {
            pages[from.page].remove(at: from.index)
        }
        return normalize(Layout(pages: pages), capacity: capacity)
    }

    /// Deshace una carpeta: sus apps quedan sueltas en su lugar, en el mismo orden.
    static func dissolveFolder(_ layout: Layout, folderID: UUID, capacity: Int) -> Layout {
        var pages = layout.pages
        for p in pages.indices {
            if let i = pages[p].firstIndex(where: { $0.folder?.id == folderID }), let f = pages[p][i].folder {
                pages[p].replaceSubrange(i ... i, with: f.apps.map { LayoutItem.app($0) })
                return normalize(Layout(pages: pages), capacity: capacity)
            }
        }
        return layout
    }

    /// Mueve una app de una carpeta a la cuadrícula principal.
    /// Como en el original, una carpeta que se queda con una sola app se deshace.
    static func removeFromFolder(_ layout: Layout, appID: String, folderID: UUID,
                                 toPage page: Int, index: Int, capacity: Int) -> Layout {
        var pages = layout.pages
        var folderPos: (Int, Int)?
        for (p, pg) in pages.enumerated() {
            if let i = pg.firstIndex(where: { $0.folder?.id == folderID }) { folderPos = (p, i) }
        }
        guard let (fp, fi) = folderPos, var folder = pages[fp][fi].folder,
              let ai = folder.apps.firstIndex(of: appID) else { return layout }
        folder.apps.remove(at: ai)
        if folder.apps.isEmpty {
            pages[fp].remove(at: fi)
        } else if folder.apps.count == 1 {
            pages[fp][fi] = .app(folder.apps[0])
        } else {
            pages[fp][fi] = .folder(folder)
        }
        while pages.count <= page { pages.append([]) }
        let clamped = max(0, min(index, pages[page].count))
        pages[page].insert(.app(appID), at: clamped)
        return normalize(Layout(pages: pages), capacity: capacity)
    }

    /// Reordena dentro de una carpeta.
    static func moveInFolder(_ layout: Layout, folderID: UUID, appID: String, to index: Int) -> Layout {
        updateFolder(layout, folderID) { f in
            guard let from = f.apps.firstIndex(of: appID) else { return }
            f.apps.remove(at: from)
            f.apps.insert(appID, at: max(0, min(index, f.apps.count)))
        }
    }

    static func renameFolder(_ layout: Layout, folderID: UUID, to name: String) -> Layout {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return updateFolder(layout, folderID) { f in f.name = trimmed.isEmpty ? f.name : trimmed }
    }

    static func updateFolder(_ layout: Layout, _ folderID: UUID, _ change: (inout Folder) -> Void) -> Layout {
        var pages = layout.pages
        for p in pages.indices {
            for i in pages[p].indices {
                if case .folder(var f) = pages[p][i], f.id == folderID {
                    change(&f)
                    pages[p][i] = .folder(f)
                    return Layout(pages: pages)
                }
            }
        }
        return layout
    }

    /// Cascada de sobrantes + elimina páginas vacías (deja al menos una).
    static func normalize(_ layout: Layout, capacity: Int) -> Layout {
        Layout(pages: cascade(layout.pages, capacity: capacity, keepEmpty: false))
    }

    // MARK: helpers

    static func chunk(_ items: [LayoutItem], capacity: Int) -> [[LayoutItem]] {
        let cap = max(capacity, 1)
        guard !items.isEmpty else { return [[]] }
        return stride(from: 0, to: items.count, by: cap).map {
            Array(items[$0 ..< min($0 + cap, items.count)])
        }
    }

    static func appendToEnd(_ layout: Layout, _ item: LayoutItem, capacity: Int) -> Layout {
        var pages = layout.pages
        if pages.isEmpty || pages[pages.count - 1].count >= capacity { pages.append([]) }
        pages[pages.count - 1].append(item)
        return Layout(pages: pages)
    }

    static func cascade(_ input: [[LayoutItem]], capacity: Int, keepEmpty: Bool) -> [[LayoutItem]] {
        let cap = max(capacity, 1)
        var pages = input
        var p = 0
        while p < pages.count {
            if pages[p].count > cap {
                let overflow = Array(pages[p][cap...])
                pages[p].removeSubrange(cap...)
                if p + 1 < pages.count {
                    pages[p + 1].insert(contentsOf: overflow, at: 0)
                } else {
                    pages.append(overflow)
                }
            }
            p += 1
        }
        if !keepEmpty { pages.removeAll { $0.isEmpty } }
        return pages.isEmpty ? [[]] : pages
    }
}
