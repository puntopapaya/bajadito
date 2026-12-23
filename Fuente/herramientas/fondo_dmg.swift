// Dibuja el fondo de la ventana del instalador (.dmg).
// Uso: xcrun swift fondo_dmg.swift Nombre altoLogo salida.png salida@2x.png [logotipo.png]
// Medidas en puntos: 660 x 560. Íconos (centro, desde arriba-izquierda):
//   la app (165, 150) · Aplicaciones (495, 150) · Instrucciones.pdf (520, 360)
import AppKit

let args = CommandLine.arguments
guard args.count >= 5 else { print("Uso: fondo_dmg.swift Nombre altoLogo salida.png salida@2x.png [logotipo.png]"); exit(1) }
let logo: NSImage? = args.count > 5 ? NSImage(contentsOfFile: args[5]) : nil

let W: CGFloat = 660, H: CGFloat = 560
let papaya = NSColor(srgbRed: 0.97, green: 0.45, blue: 0.27, alpha: 1)
let ink = NSColor(srgbRed: 0.20, green: 0.17, blue: 0.15, alpha: 1)
let soft = NSColor(srgbRed: 0.45, green: 0.40, blue: 0.37, alpha: 1)

/// y medido desde arriba, como en el Finder
func up(_ y: CGFloat) -> CGFloat { H - y }

func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor,
          rect: NSRect, align: NSTextAlignment = .center) {
    let p = NSMutableParagraphStyle()
    p.alignment = align
    p.lineSpacing = 3
    NSAttributedString(string: s, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: p,
    ]).draw(in: rect)
}

func render(scale: CGFloat, to path: String) {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Fondo crema
    NSGradient(starting: NSColor(srgbRed: 1.0, green: 0.975, blue: 0.955, alpha: 1),
               ending: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1))!
        .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

    // Marca arriba: punto + logotipo
    let logoH = CGFloat(Double(args[2]) ?? 30)
    var logoW: CGFloat = 0
    if let logo, logo.size.height > 0 { logoW = logo.size.width * logoH / logo.size.height }
    let dot: CGFloat = 18, gap: CGFloat = 10
    let fallbackW: CGFloat = 150
    let groupW = dot + gap + (logo != nil ? logoW : fallbackW)
    let gx = (W - groupW) / 2
    let cy = up(46)
    papaya.setFill()
    NSBezierPath(ovalIn: NSRect(x: gx, y: cy - dot / 2, width: dot, height: dot)).fill()
    if let logo {
        logo.draw(in: NSRect(x: gx + dot + gap, y: cy - logoH / 2, width: logoW, height: logoH))
    } else {
        let f = NSFontManager.shared.convert(NSFont.systemFont(ofSize: 28, weight: .heavy), toHaveTrait: .italicFontMask)
        NSAttributedString(string: args[1], attributes: [.font: f, .foregroundColor: ink])
            .draw(at: NSPoint(x: gx + dot + gap, y: cy - 17))
    }

    // Flecha entre la app y Aplicaciones
    let ay = up(165)
    let arrow = NSBezierPath()
    arrow.lineWidth = 3.5
    arrow.lineCapStyle = .round
    arrow.setLineDash([2, 9], count: 2, phase: 0)
    arrow.move(to: NSPoint(x: 252, y: ay))
    arrow.line(to: NSPoint(x: 398, y: ay))
    papaya.setStroke()
    arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 412, y: ay))
    head.line(to: NSPoint(x: 398, y: ay + 9))
    head.line(to: NSPoint(x: 398, y: ay - 9))
    head.close()
    papaya.setFill()
    head.fill()

    text("Arrastra \(args[1]) a Aplicaciones", size: 15, weight: .semibold, color: ink,
         rect: NSRect(x: 0, y: up(286), width: W, height: 22))

    // Panel de primera vez
    let panel = NSRect(x: 28, y: up(432), width: W - 56, height: 132)
    papaya.withAlphaComponent(0.08).setFill()
    NSBezierPath(roundedRect: panel, xRadius: 16, yRadius: 16).fill()
    text("¿Primera vez?", size: 14, weight: .bold, color: papaya,
         rect: NSRect(x: 52, y: up(330), width: 360, height: 20), align: .left)
    text("\(args[1]) es gratis y no tiene firma de Apple, así que macOS te pedirá autorizarla una sola vez.\nAbre Instrucciones para ver los pasos.",
         size: 12, weight: .regular, color: soft,
         rect: NSRect(x: 52, y: up(412), width: 380, height: 78), align: .left)

    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try? png.write(to: URL(fileURLWithPath: path))
}

render(scale: 1, to: args[3])
render(scale: 2, to: args[4])
print("Fondo listo.")
