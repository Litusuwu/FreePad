import AppKit

struct AppEntry: Identifiable, Hashable, Sendable {
    let id: String              // bundle ID (o la ruta si no tiene)
    let name: String
    let url: URL
    let isAppStore: Bool        // tiene recibo del Mac App Store
    let isSystem: Bool          // del sistema (también Safari, que es un enlace a /System)
    let isSystemUtility: Bool
    let category: String?       // LSApplicationCategoryType
    let modified: Date

    var itemID: String { "app:" + id }

    /// Se puede trasladar a la Papelera (todas salvo las del sistema).
    var isRemovable: Bool { !isSystem }
}

/// Busca las apps instaladas y avisa cuando cambian (instalar/borrar).
final class AppCatalog: @unchecked Sendable {

    static let roots: [(path: String, depth: Int)] = [
        ("/Applications", 2),
        ("/System/Applications", 2),
        (NSHomeDirectory() + "/Applications", 2),
    ]

    var onChange: (@MainActor ([AppEntry]) -> Void)?

    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private let queue = DispatchQueue(label: "freepad.catalog", qos: .userInitiated)

    // MARK: escaneo

    static func scan() -> [AppEntry] {
        var byID: [String: AppEntry] = [:]
        var order: [String] = []
        let fm = FileManager.default
        for root in roots {
            for url in findApps(in: URL(fileURLWithPath: root.path), depth: root.depth, fm: fm) {
                guard let entry = makeEntry(url, fm: fm), byID[entry.id] == nil else { continue }
                byID[entry.id] = entry
                order.append(entry.id)
            }
        }
        return order.compactMap { byID[$0] }
    }

    private static func findApps(in dir: URL, depth: Int, fm: FileManager) -> [URL] {
        // Sin .skipsHiddenFiles: /Applications/Safari.app es un enlace con el atributo "oculto"
        guard depth > 0,
              let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: []) else { return [] }
        var result: [URL] = []
        for url in contents where !url.lastPathComponent.hasPrefix(".") {
            if url.pathExtension == "app" {
                result.append(url)
            } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                result.append(contentsOf: findApps(in: url, depth: depth - 1, fm: fm))
            }
        }
        return result
    }

    private static func makeEntry(_ url: URL, fm: FileManager) -> AppEntry? {
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary ?? [:]
        // Como el original, salen todas las apps, también las de barra de menús (LSUIElement:
        // Raycast, Apps, Siri, Mission Control...). Solo se ocultan los ayudantes sin interfaz
        // que no están directamente en una carpeta de Aplicaciones.
        let parent = url.deletingLastPathComponent().path
        let topLevel = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        "/Applications/Utilities"].contains(parent)
        if isTrue(info["LSBackgroundOnly"]) && !topLevel { return nil }

        let id = bundle?.bundleIdentifier ?? url.path
        if id == Bundle.main.bundleIdentifier { return nil }   // no mostrarse a sí misma

        var name = fm.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        let path = url.path
        let isSystem = path.hasPrefix("/System/") || url.resolvingSymlinksInPath().path.hasPrefix("/System/")
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return AppEntry(
            id: id,
            name: name,
            url: url,
            isAppStore: !isSystem && fm.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path),
            isSystem: isSystem,
            isSystemUtility: path.hasPrefix("/System/Applications/Utilities/") || path.hasPrefix("/Applications/Utilities/"),
            category: info["LSApplicationCategoryType"] as? String,
            modified: modified
        )
    }

    private static func isTrue(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let s = value as? String { return s == "1" || s.lowercased() == "true" || s.lowercased() == "yes" }
        if let n = value as? NSNumber { return n.boolValue }
        return false
    }

    // MARK: vigilar cambios

    func startWatching() {
        stopWatching()
        var dirs: [String] = []
        for root in Self.roots {
            dirs.append(root.path)
            if let subs = try? FileManager.default.contentsOfDirectory(atPath: root.path) {
                for sub in subs where !sub.hasSuffix(".app") && !sub.hasPrefix(".") {
                    var isDir: ObjCBool = false
                    let p = root.path + "/" + sub
                    if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { dirs.append(p) }
                }
            }
        }
        for dir in dirs {
            let fd = open(dir, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
            src.setEventHandler { [weak self] in self?.scheduleRescan() }
            src.setCancelHandler { close(fd) }
            src.resume()
            sources.append(src)
        }
    }

    func stopWatching() {
        sources.forEach { $0.cancel() }
        sources.removeAll()
    }

    /// Siempre corre en `queue`, así `pending` no tiene carreras.
    func scheduleRescan(delay: TimeInterval = 1.0) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                let apps = AppCatalog.scan()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.onChange?(apps)
                        self?.startWatching()   // por si se creó una subcarpeta nueva
                    }
                }
            }
            self.pending = work
            self.queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }
}

// MARK: - Nombres de carpeta por categoría

enum CategoryNames {
    static let map: [String: String] = [
        "public.app-category.productivity": "Productividad",
        "public.app-category.developer-tools": "Desarrollo",
        "public.app-category.utilities": "Utilidades",
        "public.app-category.graphics-design": "Diseño",
        "public.app-category.photography": "Fotografía",
        "public.app-category.video": "Video",
        "public.app-category.music": "Música",
        "public.app-category.entertainment": "Entretenimiento",
        "public.app-category.social-networking": "Redes sociales",
        "public.app-category.education": "Educación",
        "public.app-category.finance": "Finanzas",
        "public.app-category.business": "Negocios",
        "public.app-category.news": "Noticias",
        "public.app-category.reference": "Referencia",
        "public.app-category.lifestyle": "Estilo de vida",
        "public.app-category.healthcare-fitness": "Salud",
        "public.app-category.medical": "Salud",
        "public.app-category.travel": "Viajes",
        "public.app-category.weather": "Tiempo",
        "public.app-category.sports": "Deportes",
        "public.app-category.books": "Libros",
    ]

    /// Nombres automáticos (claves del catálogo de traducciones). Un nombre que el usuario
    /// escribió se muestra tal cual; uno automático, en el idioma actual.
    static let autoNames: Set<String> = Set(map.values).union(["Juegos", "Carpeta", "Utilidades"])

    static func display(_ name: String) -> String {
        autoNames.contains(name) ? Bundle.main.localizedString(forKey: name, value: name, table: nil) : name
    }

    static func name(for category: String?) -> String? {
        guard let category else { return nil }
        if category.hasPrefix("public.app-category.") && category.contains("games") { return "Juegos" }
        return map[category]
    }

    static func folderName(_ a: AppEntry?, _ b: AppEntry?) -> String {
        if let na = name(for: a?.category), na == name(for: b?.category) { return na }
        return name(for: a?.category) ?? name(for: b?.category) ?? "Carpeta"
    }
}
