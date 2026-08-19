import AppKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconsetURL = root.appendingPathComponent("AppBundle/PromptEnricher.iconset", isDirectory: true)

try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let iconFiles: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for iconFile in iconFiles {
    let image = renderIcon(size: iconFile.pixels)
    let outputURL = iconsetURL.appendingPathComponent(iconFile.name)
    guard
        let tiffData = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiffData),
        let pngData = bitmap.representation(using: .png, properties: [:])
    else {
        throw IconError.renderFailed(iconFile.name)
    }

    try pngData.write(to: outputURL)
}

enum IconError: Error {
    case renderFailed(String)
}

func renderIcon(size: Int) -> NSImage {
    let canvas = CGFloat(size)
    let image = NSImage(size: NSSize(width: canvas, height: canvas))

    image.lockFocus()
    defer { image.unlockFocus() }

    NSGraphicsContext.current?.imageInterpolation = .high
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: canvas, height: canvas).fill()

    let bounds = NSRect(x: 0, y: 0, width: canvas, height: canvas)
    let radius = canvas * 0.22
    let backgroundPath = NSBezierPath(roundedRect: bounds.insetBy(dx: canvas * 0.055, dy: canvas * 0.055), xRadius: radius, yRadius: radius)
    let gradient = NSGradient(colors: [
        NSColor(red: 0.10, green: 0.23, blue: 0.95, alpha: 1),
        NSColor(red: 0.03, green: 0.60, blue: 0.82, alpha: 1)
    ])
    gradient?.draw(in: backgroundPath, angle: 135)

    NSColor.white.withAlphaComponent(0.18).setStroke()
    backgroundPath.lineWidth = max(1, canvas * 0.018)
    backgroundPath.stroke()

    let shadow = NSShadow()
    shadow.shadowBlurRadius = canvas * 0.03
    shadow.shadowOffset = NSSize(width: 0, height: -canvas * 0.012)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.set()

    drawWand(in: bounds)
    drawSparkle(center: CGPoint(x: canvas * 0.68, y: canvas * 0.70), radius: canvas * 0.11)
    drawSparkle(center: CGPoint(x: canvas * 0.79, y: canvas * 0.50), radius: canvas * 0.07)
    drawSparkle(center: CGPoint(x: canvas * 0.35, y: canvas * 0.73), radius: canvas * 0.055)

    return image
}

func drawWand(in bounds: NSRect) {
    let canvas = bounds.width
    let start = CGPoint(x: canvas * 0.30, y: canvas * 0.28)
    let end = CGPoint(x: canvas * 0.64, y: canvas * 0.62)

    let wand = NSBezierPath()
    wand.move(to: start)
    wand.line(to: end)
    wand.lineCapStyle = .round
    wand.lineWidth = canvas * 0.105
    NSColor.white.setStroke()
    wand.stroke()

    let inner = NSBezierPath()
    inner.move(to: start)
    inner.line(to: end)
    inner.lineCapStyle = .round
    inner.lineWidth = canvas * 0.052
    NSColor(red: 0.96, green: 0.93, blue: 1.0, alpha: 1).setStroke()
    inner.stroke()

    let band = NSBezierPath()
    band.move(to: CGPoint(x: canvas * 0.46, y: canvas * 0.42))
    band.line(to: CGPoint(x: canvas * 0.54, y: canvas * 0.50))
    band.lineCapStyle = .round
    band.lineWidth = canvas * 0.058
    NSColor(red: 0.08, green: 0.38, blue: 0.90, alpha: 1).setStroke()
    band.stroke()
}

func drawSparkle(center: CGPoint, radius: CGFloat) {
    let path = NSBezierPath()
    path.move(to: CGPoint(x: center.x, y: center.y + radius))
    path.line(to: CGPoint(x: center.x + radius * 0.27, y: center.y + radius * 0.27))
    path.line(to: CGPoint(x: center.x + radius, y: center.y))
    path.line(to: CGPoint(x: center.x + radius * 0.27, y: center.y - radius * 0.27))
    path.line(to: CGPoint(x: center.x, y: center.y - radius))
    path.line(to: CGPoint(x: center.x - radius * 0.27, y: center.y - radius * 0.27))
    path.line(to: CGPoint(x: center.x - radius, y: center.y))
    path.line(to: CGPoint(x: center.x - radius * 0.27, y: center.y + radius * 0.27))
    path.close()

    NSColor.white.setFill()
    path.fill()
}
