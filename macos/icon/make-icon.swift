// make-icon.swift: the app icon from a rendered localization image.
//
//   swift make-icon.swift <background.png> <out-dir>
//
// Draws the macOS icon shape (a rounded square on a 1024 pt canvas) filled
// with the rendered image, darkened a little, with a microscope
// in the middle and the name under it, then writes the PNGs of an iconset and runs iconutil to make
// rapidSTORM.icns in <out-dir>.
import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count == 3, let background = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write("usage: make-icon.swift <background.png> <out-dir>\n".data(using: .utf8)!)
    exit(2)
}
let outDir = URL(fileURLWithPath: args[2])
let size: CGFloat = 1024
let canvas = NSImage(size: NSSize(width: size, height: size))
canvas.lockFocus()
let inset: CGFloat = 100            // Apple's grid: the icon body is 824 pt of the 1024 pt canvas
let body = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let shape = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)

// Drop shadow under the body.
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowBlurRadius = 20
shadow.shadowOffset = NSSize(width: 0, height: -8)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
shadow.set()
NSColor.black.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

// The rendered image, scaled to fill the body, slightly darkened for contrast.
NSGraphicsContext.saveGraphicsState()
shape.addClip()
// The engine's PNG carries its colour key along the bottom edge; take the
// largest square of the image above it, and zoom in a little.
let bg = background.size
let side = min(bg.width, bg.height) * 0.9
let source = NSRect(x: (bg.width - side) / 2, y: bg.height - side - bg.height * 0.03, width: side, height: side)
background.draw(in: body, from: source, operation: .sourceOver, fraction: 1)
NSColor.black.withAlphaComponent(0.22).setFill()
body.fill(using: .sourceOver)
NSGraphicsContext.restoreGraphicsState()

// The microscope, drawn as paths (SF Symbols are not available to a plain
// script): white, with a soft shadow so it reads on the bright ring too.
NSGraphicsContext.saveGraphicsState()
let glow = NSShadow()
glow.shadowBlurRadius = 24
glow.shadowOffset = NSSize(width: 0, height: -5)
glow.shadowColor = NSColor.black.withAlphaComponent(0.8)
glow.set()
NSColor.white.setStroke()
NSColor.white.setFill()
let cx = body.midX, cy = body.midY
let u: CGFloat = body.width / 125          // the glyph spans about 60 % of the body
func stroke(_ path: NSBezierPath, _ width: CGFloat) {
    path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round; path.stroke()
}
// Base plate.
NSBezierPath(roundedRect: NSRect(x: cx - 22 * u, y: cy - 29 * u, width: 44 * u, height: 6.5 * u), xRadius: 3.25 * u, yRadius: 3.25 * u).fill()
// Pillar up the right, curving over to hold the tube.
let arm = NSBezierPath()
arm.move(to: NSPoint(x: cx + 15 * u, y: cy - 23 * u))
arm.line(to: NSPoint(x: cx + 15 * u, y: cy + 12 * u))
arm.curve(to: NSPoint(x: cx - 3 * u, y: cy + 20 * u),
          controlPoint1: NSPoint(x: cx + 15 * u, y: cy + 20 * u),
          controlPoint2: NSPoint(x: cx + 6 * u, y: cy + 20 * u))
stroke(arm, 6 * u)
// Stage, fixed to the pillar.
NSBezierPath(roundedRect: NSRect(x: cx - 14 * u, y: cy - 6 * u, width: 30 * u, height: 4.5 * u), xRadius: 2.25 * u, yRadius: 2.25 * u).fill()
// Tube, tilted: eyepiece top left, objective down at the stage.
let tube = NSBezierPath()
tube.move(to: NSPoint(x: cx - 9 * u, y: cy + 29 * u))
tube.line(to: NSPoint(x: cx, y: cy + 1 * u))
stroke(tube, 8 * u)
let eyepiece = NSBezierPath()
eyepiece.move(to: NSPoint(x: cx - 11.5 * u, y: cy + 36 * u))
eyepiece.line(to: NSPoint(x: cx - 9.5 * u, y: cy + 30 * u))
stroke(eyepiece, 6.5 * u)
let objective = NSBezierPath()
objective.move(to: NSPoint(x: cx, y: cy + 1 * u))
objective.line(to: NSPoint(x: cx + 1.5 * u, y: cy - 3.5 * u))
stroke(objective, 5 * u)
// Focus knob on the pillar.
NSBezierPath(ovalIn: NSRect(x: cx + 10 * u, y: cy - 14 * u, width: 10 * u, height: 10 * u)).fill()
NSGraphicsContext.restoreGraphicsState()

// The name under the microscope, as the project writes it: lower-case r, capital STORM.
NSGraphicsContext.saveGraphicsState()
glow.set()
let wordmark = NSAttributedString(string: "rapidSTORM", attributes: [
    .font: NSFont.systemFont(ofSize: 11.5 * u, weight: .heavy),
    .foregroundColor: NSColor.white,
    .kern: 0.4 * u,
])
let textSize = wordmark.size()
wordmark.draw(at: NSPoint(x: cx - textSize.width / 2, y: body.minY + 10 * u))
NSGraphicsContext.restoreGraphicsState()

canvas.unlockFocus()

guard let tiff = canvas.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { exit(1) }
rep.size = NSSize(width: size, height: size)
let iconset = outDir.appendingPathComponent("rapidSTORM.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (px, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"), (256, "128x128@2x"),
                   (256, "256x256"), (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")] {
    let small = NSImage(size: NSSize(width: px, height: px))
    small.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high
    canvas.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
    small.unlockFocus()
    guard let t = small.tiffRepresentation, let r = NSBitmapImageRep(data: t), let png = r.representation(using: .png, properties: [:]) else { exit(1) }
    try! png.write(to: iconset.appendingPathComponent("icon_\(name).png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("rapidSTORM.icns").path]
try! task.run(); task.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "wrote \(outDir.appendingPathComponent("rapidSTORM.icns").path)" : "iconutil failed")
exit(task.terminationStatus)
