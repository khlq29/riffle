// Draws Riffle's icon at 1024 × 1024 and saves it as a PNG: a hand of photos fanned out, the front one
// frosted glass, on a deep indigo tile.
//
//   swift tools/make-icon.swift OUT.png          the art fills the square; macOS 26 and later round it
//   swift tools/make-icon.swift OUT.png --tile   a rounded tile with a margin and a shadow, drawn the way
//                                                macOS 11 to 15 expect
//
// build.sh icon turns the PNG into Resources/Riffle.icns.
import AppKit
import CoreImage

let side = 1024
let full = CGRect(x: 0, y: 0, width: side, height: side)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255,
                                            CGFloat(hex & 0xFF) / 255, alpha])!
}

func canvas() -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

// The photos turn about a point below them, like cards fanned out in a hand.
let pivot = CGPoint(x: 512, y: 120)
let card = CGRect(x: 512 - 200, y: 290, width: 400, height: 510)  // upright, before turning
let front = CGRect(x: 512 - 214, y: 280, width: 428, height: 562)  // a little nearer, so a little bigger

func turned(_ degrees: CGFloat) -> CGAffineTransform {
    CGAffineTransform(translationX: pivot.x, y: pivot.y)
        .rotated(by: degrees * .pi / 180)
        .translatedBy(x: -pivot.x, y: -pivot.y)
}

func cardPath(_ degrees: CGFloat, _ rect: CGRect = card) -> CGPath {
    var turn = turned(degrees)
    return CGPath(roundedRect: rect, cornerWidth: 56, cornerHeight: 56, transform: &turn)
}

func background(_ c: CGContext) {
    c.drawLinearGradient(gradient([rgb(0x4A36B8), rgb(0x1B1450), rgb(0x0E0A2E)], [0, 0.6, 1]),
                         start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
    // a warm light behind the photos
    let glow = CGPoint(x: 512, y: 560)
    c.drawRadialGradient(gradient([rgb(0xFF7AB8, 0.55), rgb(0xFF7AB8, 0)]), startCenter: glow, startRadius: 0,
                         endCenter: glow, endRadius: 470, options: [])
}

/// A photo behind the glass: a bright gradient with a sheen across the top and a thin light edge.
func photo(_ c: CGContext, degrees: CGFloat, top: UInt32, bottom: UInt32) {
    let path = cardPath(degrees)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 34, color: rgb(0x000000, 0.4))
    c.addPath(path)
    c.setFillColor(rgb(bottom))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(path)
    c.clip()
    let turn = turned(degrees)
    let high = CGPoint(x: 512, y: card.maxY).applying(turn), low = CGPoint(x: 512, y: card.minY).applying(turn)
    c.drawLinearGradient(gradient([rgb(top), rgb(bottom)]), start: high, end: low, options: [])
    let sheenEnd = CGPoint(x: 512, y: card.maxY - 170).applying(turn)
    c.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)]), start: high, end: sheenEnd, options: [])
    c.restoreGState()

    c.addPath(path)
    c.setStrokeColor(rgb(0xFFFFFF, 0.4))
    c.setLineWidth(4)
    c.strokePath()
}

/// The front photo, made of frosted glass: what's behind it shows through, blurred and lightened.
func glass(_ c: CGContext) {
    let path = cardPath(0, front)
    // its shadow falls only outside it, so the glass itself stays clear
    c.saveGState()
    c.addRect(full)
    c.addPath(path)
    c.clip(using: .evenOdd)
    c.setShadow(offset: CGSize(width: 0, height: -16), blur: 44, color: rgb(0x000000, 0.5))
    c.addPath(path)
    c.setFillColor(rgb(0x000000))
    c.fillPath()
    c.restoreGState()

    let behind = CIImage(cgImage: c.makeImage()!).clampedToExtent().applyingGaussianBlur(sigma: 34).cropped(to: full)
    let frosted = CIContext().createCGImage(behind, from: full)!
    c.saveGState()
    c.addPath(path)
    c.clip()
    c.draw(frosted, in: full)
    c.setFillColor(rgb(0xFFFFFF, 0.16))
    c.fill(full)
    c.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.42), rgb(0xFFFFFF, 0.05), rgb(0xFFFFFF, 0.12)], [0, 0.55, 1]),
                         start: CGPoint(x: front.minX, y: front.maxY), end: CGPoint(x: front.maxX, y: front.minY),
                         options: [])
    c.restoreGState()

    c.addPath(path)
    c.setStrokeColor(rgb(0xFFFFFF, 0.9))
    c.setLineWidth(8)
    c.strokePath()
}

/// Apple's tile shape for macOS 11 to 15: a squircle, rounder than a rounded rectangle at the corners.
func squircle(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let steps = 1440
    for step in 0...steps {
        let t = CGFloat(step) / CGFloat(steps) * 2 * .pi
        let x = rect.midX + rect.width / 2 * (cos(t) < 0 ? -1 : 1) * pow(abs(cos(t)), 2 / 5)
        let y = rect.midY + rect.height / 2 * (sin(t) < 0 ? -1 : 1) * pow(abs(sin(t)), 2 / 5)
        step == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

let art = canvas()
background(art)
photo(art, degrees: 21, top: 0x67E8F9, bottom: 0x2563EB)   // left: sea blue
photo(art, degrees: -21, top: 0xFDE68A, bottom: 0xF43F5E)  // right: sunset
glass(art)
var icon = art.makeImage()!

if CommandLine.arguments.contains("--tile") {
    let c = canvas()
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = squircle(in: body)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.35))
    c.addPath(shape)
    c.setFillColor(rgb(0x0E0A2E))
    c.fillPath()
    c.restoreGState()
    c.addPath(shape)
    c.clip()
    c.draw(icon, in: body)
    icon = c.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let file = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(file, icon, nil)
guard CGImageDestinationFinalize(file) else { fatalError("couldn't write \(out.path)") }
