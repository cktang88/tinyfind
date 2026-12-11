// Draws TinyFind's app icon: one amber glass file picked out in front of a stack of grey files.
// Run scripts/make-icon.sh to rebuild Resources/AppIcon.icns from it.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.displayP3)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map { $0.1 } as CFArray, locations: stops.map { $0.0 })!
}

// Apple's icon grid: an 824 pt squircle centered on a 1024 pt canvas.
func squircle(_ rect: CGRect, radius r: CGFloat = 185) -> CGPath {
    let reach = r * 1.6
    let n: CGFloat = 3.4
    let path = CGMutablePath()
    let corners = [
        CGPoint(x: rect.maxX - reach, y: rect.minY + reach),
        CGPoint(x: rect.maxX - reach, y: rect.maxY - reach),
        CGPoint(x: rect.minX + reach, y: rect.maxY - reach),
        CGPoint(x: rect.minX + reach, y: rect.minY + reach),
    ]
    let startAngles: [CGFloat] = [-.pi / 2, 0, .pi / 2, .pi]
    for (i, corner) in corners.enumerated() {
        for k in 0...60 {
            let t = startAngles[i] + CGFloat(k) / 60 * .pi / 2
            let c = cos(t), s = sin(t)
            let x = corner.x + reach * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
            let y = corner.y + reach * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
            if i == 0 && k == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
    }
    path.closeSubpath()
    return path
}

func fillLinear(_ ctx: CGContext, _ path: CGPath, _ g: CGGradient, from: CGPoint, to: CGPoint) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func fillRadial(_ ctx: CGContext, _ path: CGPath, _ g: CGGradient, center: CGPoint, radius: CGFloat) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    ctx.restoreGState()
}

// Fills the path with a shadow; draw the real fill on top. Negative y moves the shadow down.
func shadowed(_ ctx: CGContext, _ path: CGPath, offset: CGSize, blur: CGFloat, color: CGColor, fill: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: offset, blur: blur, color: color)
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
    ctx.restoreGState()
}

// A glow along the inside of a path's edge.
func innerEdge(_ ctx: CGContext, _ path: CGPath, width: CGFloat, color: CGColor, offsetY: CGFloat = 0, blur: CGFloat) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.translateBy(x: 0, y: offsetY)
    ctx.setShadow(offset: .zero, blur: blur, color: color)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}

// A file sheet with its folded corner at the top right.
func sheet(_ r: CGRect, fold f: CGFloat, radius rr: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.minX + rr, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX - f, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - f))
    p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: rr)
    p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: rr)
    p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: rr)
    p.closeSubpath()
    return p
}

func flap(_ r: CGRect, fold f: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: r.maxX - f, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX - f, y: r.maxY - f + 16))
    p.addQuadCurve(to: CGPoint(x: r.maxX - f + 16, y: r.maxY - f), control: CGPoint(x: r.maxX - f, y: r.maxY - f))
    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - f))
    p.closeSubpath()
    return p
}

func greySheet(_ ctx: CGContext, _ r: CGRect) {
    let f: CGFloat = 70
    let s = sheet(r, fold: f, radius: 40)
    shadowed(ctx, s, offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0, 0, 0, 0.55), fill: rgb(170, 166, 162))
    fillLinear(ctx, s, gradient([(0, rgb(146, 142, 138)), (1, rgb(200, 196, 192))]),
               from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
    innerEdge(ctx, s, width: 4, color: rgb(255, 255, 255, 0.4), offsetY: -2, blur: 2)
    let fl = flap(r, fold: f)
    shadowed(ctx, fl, offset: CGSize(width: -4, height: -6), blur: 10, color: rgb(0, 0, 0, 0.35), fill: rgb(220, 217, 213))
    fillLinear(ctx, fl, gradient([(0, rgb(200, 196, 192)), (1, rgb(234, 231, 228))]),
               from: CGPoint(x: r.maxX - f, y: r.maxY - f), to: CGPoint(x: r.maxX, y: r.maxY))
}

func amberSheet(_ ctx: CGContext, _ r: CGRect) {
    let f: CGFloat = 112
    let s = sheet(r, fold: f, radius: 52)
    shadowed(ctx, s, offset: CGSize(width: 0, height: -22), blur: 46, color: rgb(0, 0, 0, 0.6), fill: rgb(120, 70, 20, 0.5))

    // See-through amber body: the grey sheet behind shows faintly.
    fillLinear(ctx, s, gradient([(0, rgb(146, 80, 12, 0.8)), (0.55, rgb(172, 104, 28, 0.68)), (1, rgb(204, 140, 58, 0.66))]),
               from: CGPoint(x: 0, y: r.minY), to: CGPoint(x: 0, y: r.maxY))
    fillRadial(ctx, s, gradient([(0, rgb(255, 186, 56, 0.55)), (1, rgb(255, 170, 40, 0))]),
               center: CGPoint(x: r.midX, y: r.minY), radius: r.width * 0.75)

    // Thick glass edge: a bright rim, then a second edge set in from it.
    innerEdge(ctx, s, width: 30, color: rgb(255, 168, 24, 0.95), blur: 22)
    innerEdge(ctx, s, width: 6, color: rgb(255, 208, 104), blur: 2)
    ctx.saveGState()
    ctx.addPath(sheet(r.insetBy(dx: 14, dy: 14), fold: f - 8, radius: 40))
    ctx.setStrokeColor(rgb(255, 214, 130, 0.55))
    ctx.setLineWidth(3)
    ctx.strokePath()
    ctx.restoreGState()
    innerEdge(ctx, s, width: 3, color: rgb(255, 250, 230, 0.85), offsetY: -4, blur: 1)

    // Light from above: a soft gloss and a crisp highlight on the top left corner.
    fillRadial(ctx, s, gradient([(0, rgb(255, 248, 230, 0.45)), (1, rgb(255, 240, 210, 0))]),
               center: CGPoint(x: r.minX + 60, y: r.maxY - 50), radius: 190)
    let glint = CGMutablePath()
    glint.move(to: CGPoint(x: r.minX + 22, y: r.maxY - 150))
    glint.addArc(tangent1End: CGPoint(x: r.minX + 22, y: r.maxY - 22), tangent2End: CGPoint(x: r.minX + 150, y: r.maxY - 22), radius: 34)
    glint.addLine(to: CGPoint(x: r.minX + 150, y: r.maxY - 22))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 6, color: rgb(255, 255, 255, 0.8))
    ctx.setStrokeColor(rgb(255, 252, 240, 0.85))
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    ctx.addPath(glint)
    ctx.strokePath()
    ctx.restoreGState()

    let fl = flap(r, fold: f)
    shadowed(ctx, fl, offset: CGSize(width: -6, height: -8), blur: 14, color: rgb(90, 40, 0, 0.55), fill: rgb(250, 180, 60))
    fillLinear(ctx, fl, gradient([(0, rgb(240, 150, 30)), (1, rgb(255, 216, 100))]),
               from: CGPoint(x: r.maxX - f, y: r.maxY - f), to: CGPoint(x: r.maxX, y: r.maxY))
    innerEdge(ctx, fl, width: 4, color: rgb(255, 240, 190, 0.9), blur: 2)
}

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// Warm charcoal tile, lit from above.
let tile = squircle(CGRect(x: 100, y: 100, width: 824, height: 824))
shadowed(ctx, tile, offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0, 0, 0, 0.28), fill: rgb(30, 28, 28))
fillLinear(ctx, tile, gradient([(0, rgb(26, 24, 24)), (1, rgb(52, 48, 46))]), from: CGPoint(x: 0, y: 100), to: CGPoint(x: 0, y: 924))
innerEdge(ctx, tile, width: 5, color: rgb(255, 255, 255, 0.45), offsetY: -3, blur: 3)

greySheet(ctx, CGRect(x: 241, y: 423, width: 312, height: 399))
greySheet(ctx, CGRect(x: 307, y: 346, width: 337, height: 406))
amberSheet(ctx, CGRect(x: 362, y: 214, width: 421, height: 477))

let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
