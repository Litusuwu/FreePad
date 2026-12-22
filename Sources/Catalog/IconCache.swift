import AppKit
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

/// Prepara los iconos de antemano como CGImage de tamaño fijo, fuera del hilo principal,
/// y los guarda en disco. Al dibujar nunca se escala un NSImage: así el scroll no da tirones.
enum IconCache {
    static let pixelSize = 256

    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("io.github.litusuwu.FreePad/icons", isDirectory: true)
    }

    /// `appearanceName`: "light" / "dark", forma parte de la clave para que los iconos
    /// claros/oscuros/tintados de macOS 26 se guarden por separado.
    static func render(_ apps: [AppEntry], appearance: NSAppearance) async -> [String: CGImage] {
        let appearanceKey = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
        let dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Lotes de 24 apps por tarea para limitar el paralelismo (CPU + E/S)
        let batches = stride(from: 0, to: apps.count, by: 24).map { Array(apps[$0 ..< min($0 + 24, apps.count)]) }
        return await withTaskGroup(of: [(String, CGImage)].self) { group in
            for batch in batches {
                group.addTask(priority: .userInitiated) {
                    batch.compactMap { app in
                        image(for: app, appearanceKey: appearanceKey, appearance: appearance, dir: dir).map { (app.id, $0) }
                    }
                }
            }
            var result: [String: CGImage] = [:]
            for await pairs in group {
                for (id, image) in pairs { result[id] = image }
            }
            return result
        }
    }

    private static func image(for app: AppEntry, appearanceKey: String, appearance: NSAppearance, dir: URL) -> CGImage? {
        let key = "\(app.url.path)|\(app.modified.timeIntervalSince1970)|\(appearanceKey)|\(pixelSize)"
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let file = dir.appendingPathComponent(hash + ".png")

        if let src = CGImageSourceCreateWithURL(file as CFURL, nil),
           let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            return cg
        }
        guard let cg = draw(app.url, appearance: appearance) else { return nil }
        if let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, cg, nil)
            CGImageDestinationFinalize(dest)
        }
        return cg
    }

    static func draw(_ url: URL, appearance: NSAppearance) -> CGImage? {
        let px = pixelSize
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        var result: CGImage?
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            icon.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            result = ctx.makeImage()
        }
        return result
    }

    static func clearDisk() {
        try? FileManager.default.removeItem(at: directory)
    }
}
