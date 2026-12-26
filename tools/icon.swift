// Renders Borderline app icon variants in the Helge Terminal / Helge Launcher style
// (dark charcoal tile, thin rim, bold geometric glyph).
// usage: swift tools/icon.swift <variant> <out.png> [size]
import AppKit

let args = CommandLine.arguments
let variant = args.count > 1 ? args[1] : "dashed-yellow"
let out = args.count > 2 ? args[2] : "assets/AppIcon.png"
let S = CGFloat(args.count > 3 ? Double(args[3])! : 1024)

let fill = CGColor(srgbRed: 16/255, green: 16/255, blue: 19/255, alpha: 1)
let rim = CGColor(srgbRed: 42/255, green: 44/255, blue: 46/255, alpha: 1)
let innerFill = CGColor(srgbRed: 28/255, green: 29/255, blue: 34/255, alpha: 1)
let yellow = CGColor(srgbRed: 252/255, green: 208/255, blue: 1/255, alpha: 1)
let offWhite = CGColor(srgbRed: 242/255, green: 243/255, blue: 245/255, alpha: 1)

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(S),
    pixelsHigh: Int(S),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

// Tile: exact proportions from Helge Terminal & Helge Launcher.
let inset = S * 0.088
let tile = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let radius = tile.width * 0.215
let rimW = variant == "rim-dashed" ? S * 0.014 : S * 0.0068
let tileRimColor = variant == "rim-dashed" ? yellow : rim

let tilePath = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.addPath(tilePath)
ctx.setFillColor(tileRimColor)
ctx.fillPath()

let innerRect = tile.insetBy(dx: rimW, dy: rimW)
ctx.addPath(CGPath(roundedRect: innerRect, cornerWidth: radius - rimW, cornerHeight: radius - rimW, transform: nil))
ctx.setFillColor(fill)
ctx.fillPath()

let u = tile.width
let stroke = u * 0.062

/// Draws a clean SF-Symbol-style rounded dashed square (4 rounded corners + 4 centered side dashes).
func drawDashedSquare(rect: CGRect, cornerR: CGFloat, lineWidth: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.setStrokeColor(color)
    ctx.setLineWidth(lineWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let r = cornerR
    let arm = r * 0.42 // short straight extension past each arc

    // Top-left corner
    ctx.move(to: CGPoint(x: minX, y: minY + r + arm))
    ctx.addLine(to: CGPoint(x: minX, y: minY + r))
    ctx.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + r, y: minY), radius: r)
    ctx.addLine(to: CGPoint(x: minX + r + arm, y: minY))

    // Top-right corner
    ctx.move(to: CGPoint(x: maxX - r - arm, y: minY))
    ctx.addLine(to: CGPoint(x: maxX - r, y: minY))
    ctx.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + r), radius: r)
    ctx.addLine(to: CGPoint(x: maxX, y: minY + r + arm))

    // Bottom-right corner
    ctx.move(to: CGPoint(x: maxX, y: maxY - r - arm))
    ctx.addLine(to: CGPoint(x: maxX, y: maxY - r))
    ctx.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - r, y: maxY), radius: r)
    ctx.addLine(to: CGPoint(x: maxX - r - arm, y: maxY))

    // Bottom-left corner
    ctx.move(to: CGPoint(x: minX + r + arm, y: maxY))
    ctx.addLine(to: CGPoint(x: minX + r, y: maxY))
    ctx.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - r), radius: r)
    ctx.addLine(to: CGPoint(x: minX, y: maxY - r - arm))

    // Four centered side dashes
    let dashHalf = rect.width * 0.085
    let midX = rect.midX, midY = rect.midY

    // Top dash
    ctx.move(to: CGPoint(x: midX - dashHalf, y: minY))
    ctx.addLine(to: CGPoint(x: midX + dashHalf, y: minY))
    // Bottom dash
    ctx.move(to: CGPoint(x: midX - dashHalf, y: maxY))
    ctx.addLine(to: CGPoint(x: midX + dashHalf, y: maxY))
    // Left dash
    ctx.move(to: CGPoint(x: minX, y: midY - dashHalf))
    ctx.addLine(to: CGPoint(x: minX, y: midY + dashHalf))
    // Right dash
    ctx.move(to: CGPoint(x: maxX, y: midY - dashHalf))
    ctx.addLine(to: CGPoint(x: maxX, y: midY + dashHalf))

    ctx.strokePath()
    ctx.restoreGState()
}

let boxSize = u * 0.54
let boxRect = CGRect(
    x: tile.midX - boxSize / 2,
    y: tile.midY - boxSize / 2,
    width: boxSize,
    height: boxSize
)
let boxRadius = boxSize * 0.20

switch variant {
case "dashed-yellow":
    drawDashedSquare(rect: boxRect, cornerR: boxRadius, lineWidth: stroke, color: yellow)

case "dashed-white":
    drawDashedSquare(rect: boxRect, cornerR: boxRadius, lineWidth: stroke, color: offWhite)

case "framed-yellow":
    // Subtle filled charcoal inner window + bold yellow outer border frame.
    let winRect = boxRect.insetBy(dx: stroke * 0.65, dy: stroke * 0.65)
    let winPath = CGPath(roundedRect: winRect, cornerWidth: boxRadius * 0.72, cornerHeight: boxRadius * 0.72, transform: nil)
    ctx.addPath(winPath)
    ctx.setFillColor(innerFill)
    ctx.fillPath()

    let framePath = CGPath(roundedRect: boxRect, cornerWidth: boxRadius, cornerHeight: boxRadius, transform: nil)
    ctx.addPath(framePath)
    ctx.setStrokeColor(yellow)
    ctx.setLineWidth(stroke)
    ctx.strokePath()

case "rim-dashed":
    drawDashedSquare(rect: boxRect, cornerR: boxRadius, lineWidth: stroke, color: yellow)

default:
    fatalError("unknown variant: \(variant)")
}

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
