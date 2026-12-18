// Draws the background of the disk image's window: an arrow from Riffle to the Applications folder and the
// words "Drag Riffle into Applications".
//   swift tools/make-dmg-background.swift OUT.png SCALE     SCALE is 1, or 2 for Retina screens
// The window is 640 × 400 points; tools/dmg-settings.py puts the two icons at either end of the arrow.
import AppKit

let scale = CGFloat(Double(CommandLine.arguments[2]) ?? 1)
let size = CGSize(width: 640, height: 400)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.scaleBy(x: scale, y: scale)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255,
                                            CGFloat(hex & 0xFF) / 255, alpha])!
}

// A violet that lightens towards the top. Below the icons, where Finder writes their names, it stays one
// mid-tone (#756BB7) so the names are readable whether Finder draws them black (light mode, 4.5:1) or
// white (dark mode, 4.6:1). The glow is kept above the icons, away from their names.
let colors = [rgb(0x756BB7), rgb(0x756BB7), rgb(0x9C93D8)] as CFArray
let stops: [CGFloat] = [0, 168 / 400, 1]
c.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: stops)!,
                     start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
let glow = CGPoint(x: 320, y: 300)
let light = [rgb(0xFFFFFF, 0.22), rgb(0xFFFFFF, 0)] as CFArray
c.drawRadialGradient(CGGradient(colorsSpace: space, colors: light, locations: nil)!, startCenter: glow,
                     startRadius: 0, endCenter: glow, endRadius: 170, options: [])

// The arrow, at the icons' height: they sit 185 points from the top, at x 170 and 470.
let y = size.height - 185
c.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: rgb(0x1B1450, 0.35))
c.setStrokeColor(rgb(0xFFFFFF, 0.95))
c.setLineWidth(6)
c.setLineCap(.round)
c.setLineJoin(.round)
c.move(to: CGPoint(x: 262, y: y))
c.addLine(to: CGPoint(x: 376, y: y))
c.move(to: CGPoint(x: 356, y: y + 18))
c.addLine(to: CGPoint(x: 378, y: y))
c.addLine(to: CGPoint(x: 356, y: y - 18))
c.strokePath()

NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
let words = NSAttributedString(string: "Drag Riffle into Applications", attributes: [
    .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
    .foregroundColor: NSColor.white,
])
words.draw(at: CGPoint(x: (size.width - words.size().width) / 2, y: 62))

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let file = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(file, c.makeImage()!, [kCGImagePropertyDPIWidth: 72 * scale,
                                                  kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
guard CGImageDestinationFinalize(file) else { fatalError("couldn't write \(out.path)") }
