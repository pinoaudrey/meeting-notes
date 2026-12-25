// Draws the glyph layers of Resources/AppIcon.icon. Run from the repo root:
//   swift scripts/make-icon.swift
// make-app.sh compiles the .icon with actool. macOS draws the glass, the
// tile, and the mask itself, so these layers hold only the white glyphs.
import AppKit

let canvas = 1024
let assets = URL(fileURLWithPath: "Resources/AppIcon.icon/Assets")
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

func bitmap() -> NSBitmapImageRep {
    NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
}

/// A symbol drawn at the canvas center, plus the box of its visible pixels.
/// A symbol's image size includes padding, so layout uses the visible pixels.
func renderSymbol(_ name: String, pointSize: CGFloat, colors: [NSColor]) -> (rep: NSBitmapImageRep, visible: NSRect) {
    let rep = bitmap()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        .applying(.init(paletteColors: colors))
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)!
        .withSymbolConfiguration(config)!
    let size = symbol.size
    symbol.draw(in: NSRect(x: (CGFloat(canvas) - size.width) / 2, y: (CGFloat(canvas) - size.height) / 2,
                           width: size.width, height: size.height))
    NSGraphicsContext.restoreGraphicsState()

    var minX = canvas, minY = canvas, maxX = 0, maxY = 0
    for y in 0..<canvas {
        for x in 0..<canvas where rep.colorAt(x: x, y: y)!.alphaComponent > 0.05 {
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
    }
    // colorAt counts rows from the top; drawing counts from the bottom.
    let visible = NSRect(x: minX, y: canvas - 1 - maxY, width: maxX - minX + 1, height: maxY - minY + 1)
    return (rep, visible)
}

func writeLayer(_ name: String, _ draw: () -> Void) throws {
    let rep = bitmap()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: assets.appendingPathComponent(name))
    print("Wrote Resources/AppIcon.icon/Assets/\(name)")
}

// calendar.badge.clock supplies the calendar with its notch and the badge
// position. The badge itself is swapped for the outline clock.
// Palette colors run badge first, then calendar.
let point: CGFloat = 640
let calendar = renderSymbol("calendar.badge.clock", pointSize: point, colors: [.clear, .white])
let badge = renderSymbol("calendar.badge.clock", pointSize: point, colors: [.white, .clear]).visible
let clock = renderSymbol("clock", pointSize: point * 0.4, colors: [.white])

// Balance between the calendar's center and the whole mark's center, so the
// badge neither drags the mark sideways nor leaves it lopsided.
let mark = calendar.visible.union(badge)
let center = CGFloat(canvas) / 2
let offset = NSPoint(x: center - (calendar.visible.midX + mark.midX) / 2,
                     y: center - (calendar.visible.midY + mark.midY) / 2)

try writeLayer("calendar.png") {
    calendar.rep.draw(in: NSRect(x: offset.x, y: offset.y, width: CGFloat(canvas), height: CGFloat(canvas)),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
}
try writeLayer("clock.png") {
    clock.rep.draw(in: badge.offsetBy(dx: offset.x, dy: offset.y), from: clock.visible,
                   operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
}
