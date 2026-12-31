import AppKit

let arguments = CommandLine.arguments
if arguments.count == 4 && arguments[1] == "--set-icon" {
    guard let image = NSImage(contentsOfFile: arguments[2]),
          NSWorkspace.shared.setIcon(image, forFile: arguments[3], options: []) else {
        fatalError("Could not set the disk image's Finder icon")
    }
    exit(0)
}

let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
let artwork = URL(fileURLWithPath: "companion/artwork", isDirectory: true)
func vector(_ name: String) throws -> NSImage {
    let data = try Data(contentsOf: artwork.appendingPathComponent(name + ".svg"))
    guard let image = NSImage(data: data) else { fatalError("Invalid SVG: " + name) }
    return image
}
let app = try vector("Mysterium")
let badge = try vector("Download")
let menu = try vector("Menu")

func png(_ width: Int, _ height: Int, at url: URL, draw: (NSRect) -> Void) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current?.imageInterpolation = .high
    let rect = NSRect(x: 0, y: 0, width: width, height: height)
    NSColor.clear.setFill()
    rect.fill(using: .copy)
    draw(rect)
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}

func icon(_ rect: NSRect, installer: Bool) {
    let pad = (rect.width * 100 / 1024).rounded()
    app.draw(in: rect.insetBy(dx: pad, dy: pad))
    if installer { badge.draw(in: rect) }
}

for name in ["Mysterium", "Mysterium-installer"] {
    let folder = output.appendingPathComponent(name + ".iconset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 1 ? "" : "@2x"
            let file = folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
            try png(points * scale, points * scale, at: file) { icon($0, installer: name.hasSuffix("-installer")) }
        }
    }
}
for pixels in [18, 36, 180] {
    try png(pixels, pixels, at: output.appendingPathComponent("menu-\(pixels).png")) { menu.draw(in: $0) }
}

// Check the same template against both menu bar appearances at 1x and 2x.
func sample(_ rect: NSRect, dark: Bool) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    if dark {
        NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
    }
    menu.draw(in: rect)
    if dark {
        NSColor.white.setFill()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.current?.cgContext.endTransparencyLayer()
    }
}
try png(936, 368, at: output.appendingPathComponent("Mysterium-icons.png")) { frame in
    NSColor(white: 0.97, alpha: 1).setFill()
    frame.fill()
    for (index, label) in ["App & Dock", "Menu bar", "Installer"].enumerated() {
        let x = CGFloat(156 + index * 312)
        if index == 1 {
            for row in [0, 1] {
                let dark = row == 0
                let y = CGFloat(141 + 104 * row)
                let bar = NSRect(x: x - 118, y: y - 46, width: 236, height: 92)
                NSColor(white: dark ? 0.15 : 0.90, alpha: 1).setFill()
                NSBezierPath(roundedRect: bar, xRadius: 16, yRadius: 16).fill()
                for (offset, size) in [(-64, 54), (10, 36), (74, 18)] {
                    let edge = CGFloat(size)
                    sample(NSRect(x: x + CGFloat(offset) - edge / 2, y: y - edge / 2, width: edge, height: edge), dark: dark)
                }
            }
        } else {
            icon(NSRect(x: x - 144, y: 49, width: 288, height: 288), installer: index == 2)
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20, weight: .medium),
                                                         .foregroundColor: NSColor(white: 0.22, alpha: 1)]
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: x - size.width / 2, y: 27), withAttributes: attributes)
    }
}
