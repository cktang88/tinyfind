// Draws TinyFind's app icon: a machined loupe finding an orange file on a warm aluminum tile.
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

func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
}

func ring(_ c: CGPoint, outer: CGFloat, inner: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.addPath(circle(c, outer))
    p.addPath(circle(c, inner))
    return p
}

func fillLinear(_ ctx: CGContext, _ path: CGPath, _ g: CGGradient, from: CGPoint, to: CGPoint, evenOdd: Bool = false) {
    ctx.saveGState()
    ctx.addPath(path)
    if evenOdd { ctx.clip(using: .evenOdd) } else { ctx.clip() }
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func fillRadial(_ ctx: CGContext, _ path: CGPath, _ g: CGGradient, center: CGPoint, radius: CGFloat, focus: CGPoint? = nil) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawRadialGradient(g, startCenter: focus ?? center, startRadius: 0, endCenter: center, endRadius: radius,
                           options: [.drawsAfterEndLocation])
    ctx.restoreGState()
}

// Shadow offsets are in device space (y up), so a negative y moves the shadow down.
func dropShadow(_ ctx: CGContext, _ path: CGPath, offsetY: CGFloat, blur: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: offsetY), blur: blur, color: color)
    ctx.addPath(path)
    ctx.setFillColor(rgb(0, 0, 0, 1))
    ctx.fillPath()
    ctx.restoreGState()
}

func innerStroke(_ ctx: CGContext, _ clipPath: CGPath, _ strokePath: CGPath, width: CGFloat, color: CGColor, offsetY: CGFloat, blur: CGFloat) {
    ctx.saveGState()
    ctx.addPath(clipPath)
    ctx.clip()
    ctx.translateBy(x: 0, y: offsetY)
    ctx.setShadow(offset: .zero, blur: blur, color: color)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.addPath(strokePath)
    ctx.strokePath()
    ctx.restoreGState()
}

// Palette: Braun warm grey, graphite, one orange.
let orange = rgb(255, 92, 20)
let tileTop = rgb(236, 234, 229)
let tileBottom = rgb(206, 202, 195)

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

// Tile
let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let tile = squircle(tileRect)
dropShadow(ctx, tile, offsetY: -14, blur: 30, color: rgb(0, 0, 0, 0.30))
dropShadow(ctx, tile, offsetY: -2, blur: 4, color: rgb(0, 0, 0, 0.22))
fillLinear(ctx, tile, gradient([(0, tileTop), (1, tileBottom)]), from: CGPoint(x: 0, y: 100), to: CGPoint(x: 0, y: 924))
innerStroke(ctx, tile, tile, width: 3, color: rgb(140, 134, 126, 0.55), offsetY: 0, blur: 0)
innerStroke(ctx, tile, tile, width: 5, color: rgb(255, 255, 255, 1), offsetY: 4, blur: 0.8)
innerStroke(ctx, tile, tile, width: 6, color: rgb(110, 102, 92, 0.40), offsetY: -4, blur: 2)

// Loupe geometry: outer chamfer, flat tick face, two-step eyepiece wall, then glass
let c = CGPoint(x: 456, y: 456)
let rOuter: CGFloat = 236
let rFace: CGFloat = 222
let rWall: CGFloat = 190
let rStep: CGFloat = 178
let rGlass: CGFloat = 164
let handleAngle: CGFloat = .pi / 4

func alongHandle(_ rect: CGRect, corner: CGFloat) -> CGPath {
    var t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: handleAngle)
    return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: &t)
}

// Point at a distance along the handle axis (u) and across it (v, negative = upper side).
func handlePoint(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
    CGPoint(x: c.x + u * cos(handleAngle) - v * sin(handleAngle), y: c.y + u * sin(handleAngle) + v * cos(handleAngle))
}

// Satin turned metal: brightness from light straight above, with a faint sheen mirrored left-right.
func turnedMetal(_ ctx: CGContext, _ path: CGPath, center: CGPoint, radius: CGFloat, base: CGFloat) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip(using: .evenOdd)
    let steps = 720
    for i in 0..<steps {
        let a0 = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let a1 = CGFloat(i + 1) / CGFloat(steps) * 2 * .pi + 0.004
        let v = base + 30 * -sin(a0) - 7 * cos(2 * a0)
        let wedge = CGMutablePath()
        wedge.move(to: center)
        wedge.addArc(center: center, radius: radius + 2, startAngle: a0, endAngle: a1, clockwise: false)
        wedge.closeSubpath()
        ctx.addPath(wedge)
        ctx.setFillColor(rgb(v, v, v + 2))
        ctx.fillPath()
    }
    ctx.restoreGState()
}

func verticalRing(_ outer: CGFloat, _ inner: CGFloat, _ stops: [(CGFloat, CGColor)]) {
    fillLinear(ctx, ring(c, outer: outer, inner: inner), gradient(stops),
               from: CGPoint(x: c.x, y: c.y - outer), to: CGPoint(x: c.x, y: c.y + outer), evenOdd: true)
}

// Handle: anodized graphite bar, lit along its upper side
let handleLength: CGFloat = 218
let handleWidth: CGFloat = 92
let handleStart = rOuter - 20
let handle = alongHandle(CGRect(x: handleStart, y: -handleWidth / 2, width: handleLength + 20, height: handleWidth), corner: handleWidth / 2)
dropShadow(ctx, handle, offsetY: -18, blur: 24, color: rgb(40, 30, 20, 0.30))
dropShadow(ctx, handle, offsetY: -3, blur: 3, color: rgb(30, 22, 14, 0.45))
fillLinear(ctx, handle, gradient([(0, rgb(104, 104, 110)), (0.14, rgb(150, 150, 156)), (0.32, rgb(72, 72, 78)), (0.82, rgb(34, 34, 38)), (1, rgb(78, 78, 82))]),
           from: handlePoint(0, -handleWidth / 2), to: handlePoint(0, handleWidth / 2))
ctx.saveGState()
ctx.addPath(handle)
ctx.clip()
ctx.setLineCap(.round)
ctx.setLineWidth(3)
ctx.setStrokeColor(rgb(255, 255, 255, 0.75))
ctx.move(to: handlePoint(rOuter + 34, -handleWidth / 2 + 13))
ctx.addLine(to: handlePoint(rOuter + handleLength - 50, -handleWidth / 2 + 13))
ctx.strokePath()
ctx.restoreGState()
innerStroke(ctx, handle, handle, width: 3, color: rgb(255, 255, 255, 0.40), offsetY: 2, blur: 0.8)

// Collar: polished machined ring with crisp edges
let collarLen: CGFloat = 38
let collar = alongHandle(CGRect(x: rOuter - 10, y: -handleWidth / 2 - 7, width: collarLen, height: handleWidth + 14), corner: 6)
dropShadow(ctx, collar, offsetY: -3, blur: 3, color: rgb(20, 14, 8, 0.5))
fillLinear(ctx, collar, gradient([(0, rgb(236, 236, 236)), (0.22, rgb(255, 255, 255)), (0.27, rgb(206, 206, 208)),
                                  (0.7, rgb(150, 150, 154)), (0.92, rgb(108, 108, 112)), (1, rgb(150, 150, 154))]),
           from: handlePoint(0, -handleWidth / 2 - 7), to: handlePoint(0, handleWidth / 2 + 7))
ctx.saveGState()
ctx.addPath(collar)
ctx.clip()
ctx.setLineWidth(2)
for u in [rOuter + collarLen / 2 - 1] {
    ctx.setStrokeColor(rgb(80, 80, 84, 0.7))
    ctx.move(to: handlePoint(u, -handleWidth))
    ctx.addLine(to: handlePoint(u, handleWidth))
    ctx.strokePath()
    ctx.setStrokeColor(rgb(255, 255, 255, 0.7))
    ctx.move(to: handlePoint(u + 2, -handleWidth))
    ctx.addLine(to: handlePoint(u + 2, handleWidth))
    ctx.strokePath()
}
ctx.restoreGState()
innerStroke(ctx, collar, collar, width: 2, color: rgb(60, 60, 64, 0.6), offsetY: 0, blur: 0)

// Contact shadows under the loupe body: soft and wide, then tight where it touches the tile
let body = circle(c, rOuter)
dropShadow(ctx, body, offsetY: -24, blur: 36, color: rgb(40, 30, 20, 0.34))
dropShadow(ctx, body, offsetY: -3, blur: 3, color: rgb(30, 22, 14, 0.50))

// Ring: satin face, crisp lit top edge, darker band along the bottom
turnedMetal(ctx, ring(c, outer: rOuter, inner: rWall), center: c, radius: rOuter, base: 210)
verticalRing(rOuter, rFace, [(0, rgb(255, 255, 255)), (0.35, rgb(232, 232, 232)), (0.6, rgb(176, 176, 180)), (1, rgb(118, 118, 124))])
innerStroke(ctx, body, body, width: 3, color: rgb(255, 255, 255, 1), offsetY: 1.5, blur: 0.5)
innerStroke(ctx, body, body, width: 3, color: rgb(70, 70, 76, 0.55), offsetY: -1.5, blur: 0.5)
ctx.saveGState()
ctx.setLineWidth(1.5)
ctx.setStrokeColor(rgb(90, 90, 96, 0.5))
ctx.addPath(circle(c, rFace))
ctx.strokePath()
ctx.restoreGState()

// Ticks: 12 strong majors, 12 light minors between them
let tickOuter = rFace - 6
for i in 0..<24 {
    let angle = CGFloat(i) / 24 * 2 * .pi - .pi / 2
    let major = i % 2 == 0
    let r1 = tickOuter - (major ? 20 : 10)
    let dir = CGPoint(x: cos(angle), y: sin(angle))
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(major ? 6 : 3)
    ctx.setStrokeColor(rgb(255, 255, 255, 0.8))
    ctx.move(to: CGPoint(x: c.x + dir.x * tickOuter, y: c.y + dir.y * tickOuter + 1.5))
    ctx.addLine(to: CGPoint(x: c.x + dir.x * r1, y: c.y + dir.y * r1 + 1.5))
    ctx.strokePath()
    ctx.setStrokeColor(major ? rgb(40, 40, 44, 0.95) : rgb(70, 70, 76, 0.5))
    ctx.move(to: CGPoint(x: c.x + dir.x * tickOuter, y: c.y + dir.y * tickOuter))
    ctx.addLine(to: CGPoint(x: c.x + dir.x * r1, y: c.y + dir.y * r1))
    ctx.strokePath()
    ctx.restoreGState()
}

// Eyepiece wall: two machined steps going down to the glass, the upper wall in shadow
verticalRing(rWall, rStep, [(0, rgb(92, 92, 98)), (0.5, rgb(160, 160, 164)), (1, rgb(236, 236, 236))])
verticalRing(rStep, rGlass, [(0, rgb(58, 58, 64)), (0.5, rgb(120, 120, 126)), (1, rgb(206, 206, 208))])
ctx.saveGState()
ctx.setLineWidth(1.5)
ctx.setStrokeColor(rgb(255, 255, 255, 0.6))
ctx.addPath(circle(CGPoint(x: c.x, y: c.y + 1), rWall))
ctx.strokePath()
ctx.setStrokeColor(rgb(30, 30, 34, 0.55))
ctx.addPath(circle(c, rStep))
ctx.strokePath()
ctx.restoreGState()

// Glass: the warm tile behind it, gathered and brightened toward the center
let glass = circle(c, rGlass)
fillRadial(ctx, glass, gradient([(0, rgb(246, 243, 236)), (0.65, rgb(226, 222, 214)), (1, rgb(186, 184, 180))]),
           center: c, radius: rGlass, focus: CGPoint(x: c.x, y: c.y + 24))

// Found thing: one orange file, magnified
func filePath(center: CGPoint, width w: CGFloat, height h: CGFloat, fold f: CGFloat) -> CGPath {
    let x = center.x - w / 2, y = center.y - h / 2, r: CGFloat = 14
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x + r, y: y))
    p.addLine(to: CGPoint(x: x + w - f, y: y))
    p.addLine(to: CGPoint(x: x + w, y: y + f))
    p.addArc(tangent1End: CGPoint(x: x + w, y: y + h), tangent2End: CGPoint(x: x, y: y + h), radius: r)
    p.addArc(tangent1End: CGPoint(x: x, y: y + h), tangent2End: CGPoint(x: x, y: y), radius: r)
    p.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + w, y: y), radius: r)
    p.closeSubpath()
    return p
}
let fileCenter = CGPoint(x: c.x, y: c.y + 6)
let fileW: CGFloat = 150, fileH: CGFloat = 194, fold: CGFloat = 54
let file = filePath(center: fileCenter, width: fileW, height: fileH, fold: fold)
ctx.saveGState()
ctx.addPath(glass)
ctx.clip()
dropShadow(ctx, file, offsetY: -10, blur: 18, color: rgb(140, 50, 0, 0.35))
fillLinear(ctx, file, gradient([(0, rgb(255, 122, 48)), (1, rgb(240, 78, 10))]),
           from: CGPoint(x: 0, y: fileCenter.y - fileH / 2), to: CGPoint(x: 0, y: fileCenter.y + fileH / 2))
let foldX = fileCenter.x + fileW / 2, foldY = fileCenter.y - fileH / 2
let flap = CGMutablePath()
flap.move(to: CGPoint(x: foldX - fold, y: foldY))
flap.addLine(to: CGPoint(x: foldX - fold, y: foldY + fold - 10))
flap.addQuadCurve(to: CGPoint(x: foldX - fold + 10, y: foldY + fold), control: CGPoint(x: foldX - fold, y: foldY + fold))
flap.addLine(to: CGPoint(x: foldX, y: foldY + fold))
flap.closeSubpath()
innerStroke(ctx, file, file, width: 5, color: rgb(255, 214, 180, 0.9), offsetY: 2.5, blur: 1)
innerStroke(ctx, file, file, width: 5, color: rgb(150, 40, 0, 0.45), offsetY: -2.5, blur: 1.5)
dropShadow(ctx, flap, offsetY: -3, blur: 5, color: rgb(150, 50, 0, 0.45))
ctx.addPath(flap)
ctx.setFillColor(rgb(255, 196, 156))
ctx.fillPath()
ctx.restoreGState()

// Glass optics: shadow cast by the deep rim, bright upper inner edge, darker lower edge, crisp specular
ctx.saveGState()
ctx.addPath(glass)
ctx.clip()
innerStroke(ctx, glass, glass, width: 24, color: rgb(30, 30, 36, 0.30), offsetY: 14, blur: 14)
ctx.drawRadialGradient(gradient([(0, rgb(0, 0, 0, 0)), (0.8, rgb(0, 0, 0, 0)), (1, rgb(30, 30, 36, 0.22))]),
                       startCenter: c, startRadius: 0, endCenter: c, endRadius: rGlass, options: [])
ctx.saveGState()
ctx.setLineCap(.round)
ctx.setLineWidth(4)
ctx.setStrokeColor(rgb(255, 255, 255, 1))
ctx.addArc(center: c, radius: rGlass - 3, startAngle: 1.12 * .pi, endAngle: 1.88 * .pi, clockwise: false)
ctx.strokePath()
ctx.setLineWidth(7)
ctx.setStrokeColor(rgb(40, 40, 46, 0.28))
ctx.addArc(center: c, radius: rGlass - 4, startAngle: 0.15 * .pi, endAngle: 0.85 * .pi, clockwise: false)
ctx.strokePath()
ctx.restoreGState()
let crescent = CGMutablePath()
crescent.addPath(circle(c, rGlass - 14))
crescent.addPath(circle(CGPoint(x: c.x, y: c.y + 40), rGlass - 8))
ctx.addPath(crescent)
ctx.clip(using: .evenOdd)
ctx.drawLinearGradient(gradient([(0, rgb(255, 255, 255, 0.75)), (0.6, rgb(255, 255, 255, 0.0))]),
                       start: CGPoint(x: c.x, y: c.y - rGlass), end: CGPoint(x: c.x, y: c.y - 30), options: [])
ctx.restoreGState()

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
