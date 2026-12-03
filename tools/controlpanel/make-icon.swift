// make-icon.swift <output.iconset> — draw the Sixty Control Panel's app icon (a plain DJ mixer seen from
// above: four channels with their knobs and faders, a level meter and a crossfader) at every size an
// .iconset needs. build-app.sh compiles and runs it, then turns the .iconset into AppIcon.icns with
// iconutil. The mixer is a generic one, not a drawing of any Rane product, and carries no name or logo.
// make-icon.swift --installer-background <output.png> — the installer's background: the icon in the
// bottom-left corner of a transparent canvas the size of the installer's window, at 2x. The installer scales
// the background to its window (Installer/package/Distribution.xml), so the icon sits under the list of
// steps, clear of the text pane. Installer/build-pkg.sh runs it.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// Draws on a 1024 × 1024 canvas, origin bottom left; the caller scales the context for other sizes.
// The picture is a dark mixer on a light rounded square: four channel strips, each with three knobs over
// a channel fader, a stereo level meter between the second and third, and a crossfader across the bottom.
func drawIcon(_ ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func gradient(_ colours: [CGColor]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: colours as CFArray, locations: nil)!
    }
    func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // The background: a light rounded square on the standard macOS icon grid (824 pt inside 1024 pt).
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = roundedRect(body, 185)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0, 0, 0, 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(rgb(0.85, 0.86, 0.88))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0.96, 0.96, 0.97), rgb(0.78, 0.79, 0.82)]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.restoreGState()

    // The mixer: a dark rounded case with a shadow, and a slightly lighter faceplate inside it.
    let mixer = CGRect(x: 232, y: 160, width: 560, height: 704)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: rgb(0, 0, 0, 0.5))
    ctx.addPath(roundedRect(mixer, 48))
    ctx.setFillColor(rgb(0.08, 0.08, 0.09))
    ctx.fillPath()
    ctx.restoreGState()
    let plate = mixer.insetBy(dx: 22, dy: 22)
    ctx.saveGState()
    ctx.addPath(roundedRect(plate, 30))
    ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0.24, 0.24, 0.26), rgb(0.13, 0.13, 0.14)]),
                           start: CGPoint(x: 512, y: plate.maxY), end: CGPoint(x: 512, y: plate.minY), options: [])
    ctx.restoreGState()
    ctx.addPath(roundedRect(plate, 30))
    ctx.setStrokeColor(rgb(1, 1, 1, 0.14))
    ctx.setLineWidth(3)
    ctx.strokePath()

    // A knob: a dark cap with a light rim and a white pointer at `angle` (radians, 0 = straight up).
    func knob(_ x: CGFloat, _ y: CGFloat, _ angle: CGFloat) {
        let r: CGFloat = 25
        ctx.setFillColor(rgb(0.05, 0.05, 0.05))
        ctx.fillEllipse(in: CGRect(x: x - r - 4, y: y - r - 4, width: 2 * r + 8, height: 2 * r + 8))
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        ctx.clip()
        ctx.drawLinearGradient(gradient([rgb(0.42, 0.42, 0.45), rgb(0.16, 0.16, 0.18)]),
                               start: CGPoint(x: x - r, y: y + r), end: CGPoint(x: x + r, y: y - r), options: [])
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(0.97, 0.97, 0.98))
        ctx.setLineWidth(6)
        ctx.setLineCap(.round)
        ctx.strokeLineSegments(between: [CGPoint(x: x + 6 * sin(angle), y: y + 6 * cos(angle)),
                                         CGPoint(x: x + (r - 5) * sin(angle), y: y + (r - 5) * cos(angle))])
    }

    // A fader: its slot, and a light cap with a dark line across it, centred on `at`.
    func fader(slot: CGRect, at: CGPoint, vertical: Bool) {
        ctx.addPath(roundedRect(slot, min(slot.width, slot.height) / 2))
        ctx.setFillColor(rgb(0.03, 0.03, 0.03))
        ctx.fillPath()
        let cap = vertical ? CGRect(x: at.x - 30, y: at.y - 18, width: 60, height: 36)
                           : CGRect(x: at.x - 18, y: at.y - 30, width: 36, height: 60)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 8, color: rgb(0, 0, 0, 0.6))
        ctx.addPath(roundedRect(cap, 8))
        ctx.setFillColor(rgb(0.88, 0.88, 0.90))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(0.15, 0.15, 0.16))
        ctx.setLineWidth(5)
        ctx.setLineCap(.butt)
        if vertical {
            ctx.strokeLineSegments(between: [CGPoint(x: cap.minX + 8, y: at.y), CGPoint(x: cap.maxX - 8, y: at.y)])
        } else {
            ctx.strokeLineSegments(between: [CGPoint(x: at.x, y: cap.minY + 8), CGPoint(x: at.x, y: cap.maxY - 8)])
        }
    }

    // The four channel strips: three knobs each, then the channel fader, at a different height in each.
    let strips: [CGFloat] = [308, 412, 612, 716]
    let faderLevels: [CGFloat] = [0.85, 0.6, 0.75, 0.35]
    let knobAngles: [[CGFloat]] = [[0.0, -0.6, 0.5], [0.4, 0.0, -0.3], [-0.5, 0.3, 0.0], [0.2, 0.7, -0.4]]
    for (i, x) in strips.enumerated() {
        for (k, y) in [CGFloat(770), 690, 610].enumerated() {
            knob(x, y, knobAngles[i][k])
        }
        let slot = CGRect(x: x - 7, y: 330, width: 14, height: 210)
        fader(slot: slot, at: CGPoint(x: x, y: slot.minY + slot.height * faderLevels[i]), vertical: true)
    }

    // The level meter between the channels: two columns of lights, green, then yellow, then red at the top,
    // lit to different heights.
    for (column, lit) in [(CGFloat(494), 12), (530, 10)] {
        for segment in 0..<15 {
            let y = 340 + CGFloat(segment) * 29
            let colour = segment >= 13 ? rgb(0.95, 0.25, 0.2) : segment >= 10 ? rgb(0.98, 0.82, 0.2) : rgb(0.3, 0.88, 0.42)
            let r = CGRect(x: column - 11, y: y, width: 22, height: 20)
            if segment < lit {
                ctx.saveGState()
                ctx.setShadow(offset: .zero, blur: 10, color: colour)
                ctx.addPath(roundedRect(r, 4))
                ctx.setFillColor(colour)
                ctx.fillPath()
                ctx.restoreGState()
            } else {
                ctx.addPath(roundedRect(r, 4))
                ctx.setFillColor(rgb(0.07, 0.07, 0.08))
                ctx.fillPath()
            }
        }
    }

    // The crossfader across the bottom, its cap just off centre.
    let xslot = CGRect(x: 372, y: 233, width: 280, height: 14)
    fader(slot: xslot, at: CGPoint(x: 540, y: xslot.midY), vertical: false)
}

func writePNG(pixels: Int, to url: URL) {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon(ctx)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

/* The installer background: a 620 x 418 point canvas (the installer window's content area) at 2x, with the
   icon 150 points square, 10 points in from the bottom-left corner. */
func writeInstallerBackground(to url: URL) {
    let scale: CGFloat = 2, width = 620, height = 418, icon: CGFloat = 150, margin: CGFloat = 10
    let ctx = CGContext(data: nil, width: width * 2, height: height * 2, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.translateBy(x: margin * scale, y: margin * scale)
    ctx.scaleBy(x: icon * scale / 1024, y: icon * scale / 1024)
    drawIcon(ctx)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
}

if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--installer-background" {
    writeInstallerBackground(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-icon <output.iconset> | --installer-background <output.png>\n".data(using: .utf8)!)
    exit(2)
}
let iconset = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    writePNG(pixels: points, to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(pixels: points * 2, to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
