// Genera el fondo de la ventana del DMG (640×400 pt, @1x y @2x).
// Uso: swift scripts/dmg/render-background.swift scripts/dmg
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let size = CGSize(width: 640, height: 400)

func render(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = CGRect(origin: .zero, size: size)
    NSGradient(colors: [NSColor(srgbRed: 0.97, green: 0.98, blue: 1.0, alpha: 1),
                        NSColor(srgbRed: 0.89, green: 0.92, blue: 0.99, alpha: 1)])!.draw(in: rect, angle: -90)

    // Flecha entre el icono de la app (x=170) y Applications (x=470), a la altura de los iconos
    let y: CGFloat = 400 - 200
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 262, y: y)); arrow.line(to: CGPoint(x: 370, y: y))
    arrow.move(to: CGPoint(x: 356, y: y + 13)); arrow.line(to: CGPoint(x: 372, y: y)); arrow.line(to: CGPoint(x: 356, y: y - 13))
    arrow.lineWidth = 5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.27, green: 0.42, blue: 0.95, alpha: 0.55).setStroke()
    arrow.stroke()

    let style = NSMutableParagraphStyle(); style.alignment = .center
    let title = NSAttributedString(string: "Drag FreePad to Applications", attributes: [
        .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
        .foregroundColor: NSColor(srgbRed: 0.16, green: 0.2, blue: 0.32, alpha: 1), .paragraphStyle: style])
    title.draw(in: CGRect(x: 0, y: 62, width: 640, height: 22))
    let note = NSAttributedString(string: "Not notarized: on first launch, allow it in System Settings → Privacy & Security", attributes: [
        .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(srgbRed: 0.35, green: 0.4, blue: 0.5, alpha: 1),
        .paragraphStyle: style])
    note.draw(in: CGRect(x: 0, y: 40, width: 640, height: 18))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try! render(scale: 1).write(to: URL(fileURLWithPath: "\(outDir)/background.png"))
try! render(scale: 2).write(to: URL(fileURLWithPath: "\(outDir)/background@2x.png"))
