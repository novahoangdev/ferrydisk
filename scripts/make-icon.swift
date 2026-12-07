// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Ferrydisk contributors

// Draws the Ferrydisk app icon (1024x1024 PNG) with plain Core Graphics paths:
// a ferry carrying a drive across the water. No SF Symbols or other third-party art.
// Usage: swift make-icon.swift out.png
import AppKit

let S: CGFloat = 1024
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()

// macOS icon grid: 824x824 rounded square centred in 1024
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(colors: [rgb(0x0B2E6B), rgb(0x1B66C9), rgb(0x5BB4F5)],
           atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: tilePath, angle: 90)
NSGraphicsContext.saveGraphicsState()
tilePath.addClip()

// sun glow
NSGradient(colors: [rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)])!
    .draw(in: NSBezierPath(ovalIn: NSRect(x: 560, y: 600, width: 420, height: 420)), relativeCenterPosition: .zero)

func wave(baseY: CGFloat, amp: CGFloat, length: CGFloat, phase: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 0, y: 0))
    p.line(to: NSPoint(x: 0, y: baseY))
    var x: CGFloat = -phase
    while x < S {
        p.curve(to: NSPoint(x: x + length, y: baseY),
                controlPoint1: NSPoint(x: x + length * 0.25, y: baseY + amp),
                controlPoint2: NSPoint(x: x + length * 0.75, y: baseY - amp))
        x += length
    }
    p.line(to: NSPoint(x: S, y: 0))
    p.close()
    return p
}

// back wave
rgb(0x8FD3FF, 0.55).setFill()
wave(baseY: 385, amp: 24, length: 260, phase: 60).fill()

// hull
let hull = NSBezierPath()
hull.move(to: NSPoint(x: 205, y: 470))
hull.line(to: NSPoint(x: 819, y: 470))
hull.curve(to: NSPoint(x: 700, y: 330), controlPoint1: NSPoint(x: 800, y: 400), controlPoint2: NSPoint(x: 760, y: 340))
hull.line(to: NSPoint(x: 324, y: 330))
hull.curve(to: NSPoint(x: 205, y: 470), controlPoint1: NSPoint(x: 264, y: 340), controlPoint2: NSPoint(x: 224, y: 400))
hull.close()
NSGradient(colors: [rgb(0xF4F7FB), rgb(0xC9D6E6)])!.draw(in: hull, angle: -90)
NSGraphicsContext.saveGraphicsState()
hull.addClip()
rgb(0xE5533D).setFill()
NSBezierPath(rect: NSRect(x: 0, y: 400, width: S, height: 26)).fill()
NSGraphicsContext.restoreGraphicsState()

// cargo: an external drive
let drive = NSRect(x: 300, y: 478, width: 424, height: 230)
let drivePath = NSBezierPath(roundedRect: drive, xRadius: 46, yRadius: 46)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = rgb(0x000000, 0.28)
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowBlurRadius = 24
shadow.set()
NSGradient(colors: [rgb(0xFFD25A), rgb(0xFFA62B)])!.draw(in: drivePath, angle: -90)
NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [rgb(0xFFD25A), rgb(0xFFA62B)])!.draw(in: drivePath, angle: -90)
// front plate line + LED
rgb(0xB8650F, 0.55).setFill()
NSBezierPath(roundedRect: NSRect(x: 330, y: 515, width: 364, height: 10), xRadius: 5, yRadius: 5).fill()
rgb(0x2BD96B).setFill()
NSBezierPath(ovalIn: NSRect(x: 664, y: 540, width: 30, height: 30)).fill()

// two-way arrows on the drive (files travel both ways)
func arrow(y: CGFloat, leftToRight: Bool) {
    let p = NSBezierPath()
    p.lineWidth = 26
    p.lineCapStyle = .round
    p.lineJoinStyle = .round
    let x0: CGFloat = 390, x1: CGFloat = 610
    let (from, to) = leftToRight ? (x0, x1) : (x1, x0)
    p.move(to: NSPoint(x: from, y: y))
    p.line(to: NSPoint(x: to, y: y))
    let d: CGFloat = leftToRight ? -1 : 1
    p.move(to: NSPoint(x: to + d * 40, y: y + 34))
    p.line(to: NSPoint(x: to, y: y))
    p.line(to: NSPoint(x: to + d * 40, y: y - 34))
    rgb(0x0B2E6B).setStroke()
    p.stroke()
}
arrow(y: 668, leftToRight: true)
arrow(y: 588, leftToRight: false)

// front wave over the hull bottom
NSGradient(colors: [rgb(0x2A86E0), rgb(0x0E4AA0)])!
    .draw(in: wave(baseY: 355, amp: 26, length: 300, phase: 0), angle: -90)
rgb(0xFFFFFF, 0.55).setStroke()
let crest = NSBezierPath()
crest.lineWidth = 10
crest.lineCapStyle = .round
crest.move(to: NSPoint(x: 120, y: 318))
crest.curve(to: NSPoint(x: 400, y: 318), controlPoint1: NSPoint(x: 190, y: 344), controlPoint2: NSPoint(x: 330, y: 292))
crest.stroke()

NSGraphicsContext.restoreGraphicsState()
img.unlockFocus()

let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
