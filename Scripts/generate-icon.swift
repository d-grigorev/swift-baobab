// Generates Packaging/AppIcon.icns — a rings-chart app icon drawn in the
// baobab chart palette. Run: swift Scripts/generate-icon.swift
import AppKit

enum IconArt {
    static let palette: [NSColor] = [
        NSColor(srgbRed: 0xe0 / 255.0, green: 0x1b / 255.0, blue: 0x24 / 255.0, alpha: 1), // #e01b24
        NSColor(srgbRed: 0xff / 255.0, green: 0x78 / 255.0, blue: 0x00 / 255.0, alpha: 1), // #ff7800
        NSColor(srgbRed: 0xf6 / 255.0, green: 0xd3 / 255.0, blue: 0x2d / 255.0, alpha: 1), // #f6d32d
        NSColor(srgbRed: 0x33 / 255.0, green: 0xd1 / 255.0, blue: 0x7a / 255.0, alpha: 1), // #33d17a
        NSColor(srgbRed: 0x35 / 255.0, green: 0x84 / 255.0, blue: 0xe4 / 255.0, alpha: 1), // #3584e4
        NSColor(srgbRed: 0x91 / 255.0, green: 0x41 / 255.0, blue: 0xac / 255.0, alpha: 1)  // #9141ac
    ]

    /// Draws the icon (rounded-rect macOS frame, two sunburst rings, center
    /// disc) into the current graphics context, scaled to `size`.
    static func draw(in size: CGFloat) {
        let u = size / 1024.0 // unit scale

        // macOS-style rounded rectangle background.
        let bgPath = NSBezierPath(
            roundedRect: NSRect(x: 0, y: 0, width: size, height: size),
            xRadius: 224 * u,
            yRadius: 224 * u
        )
        let bgGradient = NSGradient(colors: [
            NSColor(srgbRed: 0.24, green: 0.25, blue: 0.27, alpha: 1),
            NSColor(srgbRed: 0.14, green: 0.15, blue: 0.16, alpha: 1)
        ])!
        bgGradient.draw(in: bgPath, angle: -90)

        let center = CGPoint(x: size / 2, y: size / 2)

        func segment(from a0: Double, to a1: Double, inner r0: Double, outer r1: Double, color: NSColor) {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: CGFloat(r1) * u,
                           startAngle: CGFloat(a0), endAngle: CGFloat(a1))
            path.appendArc(withCenter: center, radius: CGFloat(r0) * u,
                           startAngle: CGFloat(a1), endAngle: CGFloat(a0), clockwise: true)
            path.close()
            color.setFill()
            path.fill()
        }

        // Outer ring: 12 segments, alternating palette.
        for i in 0..<12 {
            let base = Double(i) * 30
            segment(
                from: base + 3, to: base + 27,
                inner: 288, outer: 388,
                color: palette[i % 6]
            )
        }

        // Inner ring: 6 segments.
        for i in 0..<6 {
            let base = Double(i) * 60
            segment(
                from: base + 4, to: base + 56,
                inner: 158, outer: 262,
                color: palette[i]
            )
        }

        // Center disc.
        let discRadius: CGFloat = 132 * u
        NSColor(srgbRed: 0.95, green: 0.96, blue: 0.95, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(
            x: center.x - discRadius, y: center.y - discRadius,
            width: discRadius * 2, height: discRadius * 2
        )).fill()
    }
}

func render(size: CGFloat) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    IconArt.draw(in: size)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fileManager = FileManager.default
let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let root = scriptDir.deletingLastPathComponent()
let iconset = root.appendingPathComponent("Packaging/AppIcon.iconset")
let icns = root.appendingPathComponent("Packaging/AppIcon.icns")

try? fileManager.removeItem(at: iconset)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)

let specs: [(base: Int, name: String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for spec in specs {
    guard let rep = render(size: CGFloat(spec.base)),
          let data = rep.representation(using: .png, properties: [:])
    else {
        FileHandle.standardError.write("failed to render \(spec.name)\n".data(using: .utf8)!)
        exit(1)
    }
    try data.write(to: iconset.appendingPathComponent(spec.name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    FileHandle.standardError.write("iconutil failed\n".data(using: .utf8)!)
    exit(1)
}

try? fileManager.removeItem(at: iconset)
print("wrote \(icns.path)")
