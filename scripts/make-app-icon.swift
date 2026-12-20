// EQ Bar's app icon: three faders on blue, matching the menu bar glyph.
//   swift scripts/make-app-icon.swift app/EQBar <preview-dir>
// writes the Icon Composer icon (icon.json and its layers) to app/EQBar/AppIcon.icon, which
// Xcode compiles for every icon style (glass, dark, tinted), and a flat preview.png on the
// standard grid to <preview-dir>.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, a])!
}
func canvas() -> CGContext {
    CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func write(_ ctx: CGContext, _ path: String) {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(d) else { fatalError("could not write \(path)") }
}

let top: UInt32 = 0x3B6CF6, bottom: UInt32 = 0x1E2F8C

/// Laid out on `tile`, measured for the 824 pt body of the standard grid.
struct Faders {
    let tile: CGRect
    var s: CGFloat { tile.width / 824 }
    let xs: [CGFloat] = [0.3, 0.5, 0.7]
    let knobs: [CGFloat] = [0.62, 0.36, 0.55]
    var low: CGFloat { tile.minY + 170 * s }
    var high: CGFloat { tile.maxY - 170 * s }
    func x(_ i: Int) -> CGFloat { tile.minX + tile.width * xs[i] }
    func knobY(_ i: Int) -> CGFloat { low + (high - low) * knobs[i] }

    func line(_ ctx: CGContext, _ i: Int, to y: CGFloat) {
        ctx.setLineWidth(26 * s); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: x(i), y: low)); ctx.addLine(to: CGPoint(x: x(i), y: y)); ctx.strokePath()
    }
    func tracks(_ ctx: CGContext, color: CGColor) {
        ctx.setStrokeColor(color)
        for i in 0..<3 { line(ctx, i, to: high) }
    }
    func lit(_ ctx: CGContext) {
        ctx.setStrokeColor(rgb(0xFFFFFF)); ctx.setFillColor(rgb(0xFFFFFF))
        for i in 0..<3 {
            line(ctx, i, to: knobY(i))
            let r = 62 * s
            ctx.fillEllipse(in: CGRect(x: x(i) - r, y: knobY(i) - r, width: 2 * r, height: 2 * r))
        }
    }
}

let dir = CommandLine.arguments[1]
let previewDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : dir
let iconDir = "\(dir)/AppIcon.icon", assets = "\(iconDir)/Assets"
try FileManager.default.createDirectory(atPath: assets, withIntermediateDirectories: true)

// Layers: full-bleed and transparent around the artwork; the system masks them to its shape
// and the background comes from the icon's fill.
let full = Faders(tile: CGRect(x: 0, y: 0, width: size, height: size))
let tracks = canvas(); full.tracks(tracks, color: rgb(0xFFFFFF)); write(tracks, "\(assets)/tracks.png")
let lit = canvas(); full.lit(lit); write(lit, "\(assets)/faders.png")

let json = """
{
  "fill" : {
    "linear-gradient" : [
      "extended-srgb:\(String(format: "%.5f,%.5f,%.5f", Double((top >> 16) & 0xff) / 255, Double((top >> 8) & 0xff) / 255, Double(top & 0xff) / 255)),1.00000",
      "extended-srgb:\(String(format: "%.5f,%.5f,%.5f", Double((bottom >> 16) & 0xff) / 255, Double((bottom >> 8) & 0xff) / 255, Double(bottom & 0xff) / 255)),1.00000"
    ]
  },
  "groups" : [
    {
      "layers" : [ { "glass" : true, "image-name" : "faders.png", "name" : "faders" } ],
      "shadow" : { "kind" : "neutral", "opacity" : 0.5 },
      "translucency" : { "enabled" : true, "value" : 0.2 }
    },
    {
      "layers" : [ { "glass" : false, "image-name" : "tracks.png", "name" : "tracks", "opacity" : 0.35 } ],
      "shadow" : { "kind" : "none", "opacity" : 0 },
      "translucency" : { "enabled" : false, "value" : 0 }
    }
  ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}
"""
try json.write(toFile: "\(iconDir)/icon.json", atomically: true, encoding: .utf8)

// Flat preview on the standard grid.
let flat = canvas()
let art = Faders(tile: CGRect(x: 100, y: 100, width: 824, height: 824))
let body = CGPath(roundedRect: art.tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
flat.addPath(body); flat.clip()
let g = CGGradient(colorsSpace: space, colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
flat.drawLinearGradient(g, start: CGPoint(x: 0, y: art.tile.maxY), end: CGPoint(x: 0, y: art.tile.minY), options: [])
art.tracks(flat, color: rgb(0xFFFFFF, 0.35)); art.lit(flat)
write(flat, "\(previewDir)/preview.png")
