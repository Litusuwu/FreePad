import AppKit
import CoreImage
import ImageIO

/// Fondo de pantalla desenfocado, calculado una vez por pantalla y apariencia, y guardado.
/// Dibujar una imagen fija cuesta casi nada; un desenfoque en vivo a pantalla completa no.
/// Los fondos dinámicos (.heic con versión clara y oscura) usan la versión de la apariencia actual.
@MainActor
final class WallpaperBackdrop {
    private struct Key: Hashable {
        let display: CGDirectDisplayID
        let url: URL
        let dark: Bool
    }

    private var cache: [CGDirectDisplayID: (key: Key, image: CGImage)] = [:]
    private let context = CIContext(options: [.cacheIntermediates: false])

    private var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func key(for screen: NSScreen) -> Key? {
        guard let id = screen.displayID, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        return Key(display: id, url: url, dark: isDark)
    }

    /// Nunca bloquea: si ya está calculado lo devuelve al momento; si no, devuelve nil
    /// (se ve el desenfoque del sistema) y llama a `ready` cuando termina en segundo plano.
    func image(for screen: NSScreen, ready: @escaping @MainActor (CGImage) -> Void) -> CGImage? {
        guard let key = key(for: screen) else { return nil }
        if let e = cache[key.display], e.key == key { return e.image }
        render(key, size: screen.frame.size, priority: .userInitiated, ready: ready)
        return nil
    }

    /// Precalcula en segundo plano (al arrancar, al cambiar de escritorio o de apariencia).
    func warm() {
        for screen in NSScreen.screens {
            guard let key = key(for: screen), cache[key.display]?.key != key else { continue }
            render(key, size: screen.frame.size, priority: .utility, ready: nil)
        }
    }

    private func render(_ key: Key, size: CGSize, priority: TaskPriority, ready: (@MainActor (CGImage) -> Void)?) {
        let ctx = context
        Task.detached(priority: priority) {
            guard let img = WallpaperBackdrop.blurred(url: key.url, dark: key.dark, screenSize: size, context: ctx) else { return }
            await MainActor.run { [weak self] in
                self?.cache[key.display] = (key, img)
                ready?(img)
            }
        }
    }

    nonisolated static func blurred(url: URL, dark: Bool, screenSize: CGSize, context: CIContext) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let index = imageIndex(in: src, dark: dark)
        // Se reduce a ~1/3 antes de desenfocar: más rápido e igual de bonito
        let maxPixel = Int(max(screenSize.width, screenSize.height) * 0.6)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary) else { return nil }
        let input = CIImage(cgImage: thumb)
        let extent = input.extent
        let output = input
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(maxPixel) / 60)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.25,
                kCIInputBrightnessKey: -0.04,
            ])
            .cropped(to: extent)
        return context.createCGImage(output, from: extent)
    }

    /// Índice de la imagen clara u oscura en un fondo dinámico. Los .heic de macOS guardan en
    /// XMP un plist en base64: `apple_desktop:apr` = {l, d}; los solares (`solar`) y por hora
    /// (`h24`) llevan {ap: {l, d}}. Si no hay nada, la primera imagen.
    nonisolated static func imageIndex(in src: CGImageSource, dark: Bool) -> Int {
        let count = CGImageSourceGetCount(src)
        guard count > 1, let md = CGImageSourceCopyMetadataAtIndex(src, 0, nil) else { return 0 }
        let want = dark ? "d" : "l"
        for name in ["apr", "solar", "h24"] {
            guard let tag = CGImageMetadataCopyTagWithPath(md, nil, "apple_desktop:\(name)" as CFString),
                  let b64 = CGImageMetadataTagCopyValue(tag) as? String,
                  let data = Data(base64Encoded: b64),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { continue }
            let dict = (plist["ap"] as? [String: Any]) ?? plist
            if let i = (dict[want] as? NSNumber)?.intValue, i >= 0, i < count { return i }
        }
        return 0
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
