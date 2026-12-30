import AppKit
import Foundation

// Renders Unnatural.icns PNGs into a .iconset directory.
// Usage: swiftc Tools/make-icon.swift ... && ./make-icon <output.iconset>

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard NSGraphicsContext.current?.cgContext != nil else {
        image.unlockFocus()
        return image
    }
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    // Rounded-square background, deep navy/charcoal with subtle vertical gradient.
    let corner = size * 0.223
    let path = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    let gradient = NSGradient(starting: NSColor(srgbRed: 0.09, green: 0.12, blue: 0.20, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.07, blue: 0.12, alpha: 1))!
    path.addClip()
    gradient.draw(in: rect, angle: 90)
    // Two opposing vertical arrows: white (up) left, teal (down) right.
    func arrow(centerX: CGFloat, pointingUp: Bool, color: NSColor) {
        let w = size * 0.13
        let len = size * 0.48
        let head = size * 0.11
        let cx = centerX
        let cy = size / 2
        let yTop = cy + len / 2
        let yBottom = cy - len / 2
        let shaftTop = pointingUp ? yTop - head : yTop
        let shaftBottom = pointingUp ? yBottom : yBottom + head
        let shaft = NSBezierPath(rect: NSRect(x: cx - w / 2, y: shaftBottom, width: w, height: shaftTop - shaftBottom))
        color.setFill()
        shaft.fill()
        let headPath = NSBezierPath()
        if pointingUp {
            headPath.move(to: NSPoint(x: cx, y: yTop))
            headPath.line(to: NSPoint(x: cx - head, y: yTop - head))
            headPath.line(to: NSPoint(x: cx + head, y: yTop - head))
        } else {
            headPath.move(to: NSPoint(x: cx, y: yBottom))
            headPath.line(to: NSPoint(x: cx - head, y: yBottom + head))
            headPath.line(to: NSPoint(x: cx + head, y: yBottom + head))
        }
        headPath.close()
        color.setFill()
        headPath.fill()
    }
    arrow(centerX: size * 0.36, pointingUp: true, color: .white)
    arrow(centerX: size * 0.64, pointingUp: false, color: NSColor(srgbRed: 0.16, green: 0.82, blue: 0.80, alpha: 1))
    image.unlockFocus()
    return image
}

func writePNG(_ image: NSImage, to url: URL) {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG for \(url.lastPathComponent)")
    }
    try! png.write(to: url, options: .atomic)
}

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon <output.iconset>\n", stderr)
    exit(1)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let specs: [(name: String, size: CGFloat)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

for spec in specs {
    writePNG(drawIcon(size: spec.size), to: output.appendingPathComponent(spec.name))
}
print("Icon set written to \(output.path)")
