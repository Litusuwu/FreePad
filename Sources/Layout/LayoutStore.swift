import Foundation

/// Guarda y carga la disposición en ~/Library/Application Support/FreePad/layout.json
enum LayoutStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FreePad", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("layout.json") }

    static func load() -> Layout? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Layout.self, from: data)
    }

    static func save(_ layout: Layout) {
        let url = fileURL
        let dir = directory
        DispatchQueue.global(qos: .utility).async {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(layout).write(to: url, options: .atomic)
            } catch {
                NSLog("FreePad: no se pudo guardar la disposición: \(error)")
            }
        }
    }

    static func reset() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
