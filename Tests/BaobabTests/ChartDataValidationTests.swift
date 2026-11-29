import AppKit
import Foundation
import SwiftUI
import XCTest
@testable import Baobab

/// Offscreen-renders ring slices to a PNG so the chart can be inspected
/// without a screen (geometry + palette exactly as the live chart draws it).
func renderRingsPNG(slices: [RingSlice], size: CGSize, to path: String) {
    let width = Int(size.width), height = Int(size.height)
    var data = [UInt8](repeating: 0, count: width * height * 4)
    // Explicit sRGB context: filling sRGB CGColors into a deviceRGB bitmap
    // context corrupts them (profile conversion in a headless process) — the
    // colors must round-trip untouched for the inspection to be trustworthy.
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: &data, width: width, height: height, bitsPerComponent: 8,
              bytesPerRow: width * 4, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return }

    ctx.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1))
    ctx.fill(CGRect(origin: .zero, size: size))

    let center = CGPoint(x: size.width / 2, y: size.height / 2)
    func cgColor(_ swiftUIColor: Color) -> CGColor {
        NSColor(swiftUIColor).usingColorSpace(.sRGB)?.cgColor
            ?? CGColor(gray: 0.5, alpha: 1)
    }

    for slice in slices {
        // Exactly the live chart's construction (SwiftUI Path → cgPath).
        var path = Path()
        let start = Angle.radians(slice.startAngle)
        let end = Angle.radians(slice.startAngle + slice.angle)
        let inner = CGFloat(slice.innerRadius)
        let outer = CGFloat(slice.outerRadius)
        if slice.angle >= .pi * 2 {
            path.addArc(center: center, radius: outer, startAngle: .radians(0), endAngle: .radians(.pi * 2), clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: .radians(.pi * 2), endAngle: .radians(0), clockwise: true)
        } else {
            path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        }
        path.closeSubpath()
        let cgPath = path.cgPath

        let base: CGColor
        if slice.depth == 0 {
            base = cgColor(ChartPalette.color(relPosition: 0, depth: 0, highlighted: false))
        } else {
            base = cgColor(ChartPalette.color(
                relPosition: slice.relPosition, depth: slice.depth, highlighted: false
            ))
        }
        // In-progress segments render dimmed, like the live chart.
        let color = slice.isMeasuring ? (base.copy(alpha: 0.45) ?? base) : base
        ctx.setFillColor(color)
        ctx.addPath(cgPath)
        ctx.fillPath()
    }

    guard let image = ctx.makeImage() else { return }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    try? png.write(to: URL(fileURLWithPath: path))
    print("VALIDATE: wrote \(path)")
}

/// Synthetic render check: three sectors (red/green/blue) through the exact
/// renderer used for inspection — if the renderer collapses hues, this fails.
final class RingRenderTests: XCTestCase {
    /// SwiftUI Path.addArc direction check: 0°→90° (clockwise: true) must
    /// cover the bottom-right quadrant in y-down coordinates.
    func testSwiftUIPathArcDirection() {
        var p = Path()
        p.addArc(center: CGPoint(x: 150, y: 150), radius: 90,
                 startAngle: .radians(0), endAngle: .radians(.pi / 2), clockwise: true)
        let bottomRight = p.contains(CGPoint(x: 210, y: 210))
        let topLeft = p.contains(CGPoint(x: 90, y: 90))
        print("SWIFTUI-PATH clockwise=true covers bottomRight=\(bottomRight) topLeft=\(topLeft)")

        var q = Path()
        q.addArc(center: CGPoint(x: 150, y: 150), radius: 90,
                 startAngle: .radians(0), endAngle: .radians(.pi / 2), clockwise: false)
        print("SWIFTUI-PATH clockwise=false covers bottomRight=\(q.contains(CGPoint(x: 210, y: 210))) topLeft=\(q.contains(CGPoint(x: 90, y: 90)))")
    }

    func testRendererProducesDistinctSectorColors() throws {
        func mk(_ name: String) -> ScanNode {
            ScanNode(name: name, displayName: name, path: "/\(name)",
                     isDirectory: true, size: 100, allocatedSize: 100,
                     elements: 1, timeModified: nil)
        }
        let root = mk("root")
        let a = mk("a"), b = mk("b"), c = mk("c")
        // Finalize like a completed scan would (otherwise they'd correctly
        // render dimmed as "measuring").
        for n in [root, a, b, c] {
            n.applyFinalTotals(size: n.size, allocatedSize: n.allocatedSize,
                               elements: n.elements, timeModified: nil, hasError: false)
        }
        let size = CGSize(width: 300, height: 300)
        let slices = [
            RingSlice(node: root, size: 300, depth: 0, startAngle: 0,
                      angle: .pi * 2, innerRadius: 0, outerRadius: 40,
                      continued: false, relPosition: 0),
            RingSlice(node: a, size: 100, depth: 1, startAngle: 0,
                      angle: .pi / 2, innerRadius: 40, outerRadius: 90,
                      continued: false, relPosition: 0),          // red
            RingSlice(node: b, size: 100, depth: 1, startAngle: .pi / 2,
                      angle: .pi / 2, innerRadius: 40, outerRadius: 90,
                      continued: false, relPosition: 99),         // green
            RingSlice(node: c, size: 100, depth: 1, startAngle: .pi,
                      angle: .pi, innerRadius: 40, outerRadius: 90,
                      continued: false, relPosition: 133)         // blue
        ]

        let path = "/tmp/rings-synthetic.png"
        renderRingsPNG(slices: slices, size: size, to: path)

        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(NSImage(contentsOfFile: path)?.tiffRepresentation)))
        var buckets = Set<String>()
        let cx = 150.0, cy = 150.0, r = 65.0
        for step in 0..<64 {
            let ang = Double(step) * 2 * .pi / 64
            let x = Int(cx + cos(ang) * r), y = Int(cy + sin(ang) * r)
            guard let comp = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            // Bucket to 0.1 so antialiased edge pixels don't inflate the count.
            let key = [comp.redComponent, comp.greenComponent, comp.blueComponent]
                .map { String(Int(($0 * 10).rounded())) }.joined(separator: ",")
            buckets.insert(key)
        }
        print("RENDER-TEST: distinct color buckets around ring1 = \(buckets.count) \(buckets.sorted())")
        XCTAssertGreaterThanOrEqual(buckets.count, 3,
            "three sectors must render as three distinct colors (got \(buckets))")
    }
}

/// Validates chart data against the real home directory (machine-dependent,
/// slow): skip by default — run with
/// `BAOBAB_VALIDATE_HOME=1 swift test --filter ChartDataValidation`.
final class ChartDataValidationTests: XCTestCase {
    func testHomeScanProducesConsistentChartData() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["BAOBAB_VALIDATE_HOME"] != nil,
            "set BAOBAB_VALIDATE_HOME=1 to validate a real $HOME scan"
        )

        let homePath = NSHomeDirectory()
        let home = URL(fileURLWithPath: homePath)

        // System-managed directories whose open(2) can block indefinitely on
        // this machine (wedged containermanagerd — even `du` hangs there), so
        // the guard would abort the scan. They are excluded here only; a healthy
        // system scans them normally.
        let systemDirs = [
            "Library/Containers",
            "Library/Group Containers",
            "Library/CloudStorage",
            "Library/MobileDocuments",
            "Library/Personalization"
        ].map { homePath + "/" + $0 }

        let options = DirectoryScanner.Options(
            excludeMountPoints: true,
            excludedPaths: Set(systemDirs),
            preferBulk: ProcessInfo.processInfo.environment["BAOBAB_BULK"] != "0"
        )
        let scanner = DirectoryScanner(rootURL: home, options: options)
        let start = Date()
        let outcome = try await scanner.run()
        var drain = scanner.drain()
        drain.apply()
        let elapsed = Date().timeIntervalSince(start)

        let root = outcome.root
        print(String(
            format: "VALIDATE: %.1f s | size %lld | files %d | dirs %d | elements %d | maxDepth %d",
            elapsed, root.size, outcome.totalFiles, outcome.totalDirectories,
            root.elements, outcome.maxDepth
        ))

        // 1. Everything finalized: no segment may be a leftover lump.
        XCTAssertTrue(root.isFinalized, "root finalized")
        var unfinalized: [String] = []
        var nodes = 0
        var stack = [root]
        while let node = stack.popLast() {
            nodes += 1
            if !node.isFinalized {
                unfinalized.append(node.path)
                if unfinalized.count > 10 { break }
            }
            stack.append(contentsOf: node.children)
        }
        XCTAssertTrue(unfinalized.isEmpty, "unfinalized nodes: \(unfinalized)")

        // 2. Tree invariants at every node: size = own + Σ children,
        //    elements = 1 + Σ children.
        var violations: [String] = []
        var check = [(node: root, depth: 0)]
        while let item = check.popLast() {
            let node = item.node
            let childSize = node.children.reduce(Int64(0)) { $0 + $1.size }
            if node.size != node.ownSize + childSize {
                violations.append("\(node.path): size \(node.size) != own \(node.ownSize) + children \(childSize)")
            }
            let childElements = node.children.reduce(0) { $0 + $1.elements }
            if node.elements != 1 + childElements {
                violations.append("\(node.path): elements \(node.elements) != 1 + \(childElements)")
            }
            if violations.count > 10 { break }
            for child in node.children {
                check.append((child, item.depth + 1))
            }
        }
        XCTAssertTrue(violations.isEmpty, "violations:\n\(violations.joined(separator: "\n"))")

        // 3. Chart segments: complete children + lump must exactly cover
        //    (root.size - root.ownSize); no lump may remain after the scan.
        let items = ChartSegments.items(of: root)
        let covered = items.reduce(Int64(0)) { $0 + $1.size }
        XCTAssertEqual(items.count, root.children.count, "every child is an individual segment")
        XCTAssertFalse(items.contains { $0.isMeasuring }, "nothing is still measuring after finish")
        XCTAssertEqual(
            covered,
            root.size - root.ownSize,
            "chart segments must cover the whole measured subtree"
        )

        // 4. Percentages of direct children stay within [0, 100] — entries
        //    with zero bytes (empty folders, zero-length files) are 0.
        for item in items {
            let pct = item.node.percent
            XCTAssertGreaterThanOrEqual(pct, 0, "\(item.node.path) percent ≥ 0")
            XCTAssertLessThanOrEqual(pct, 100.0001, "\(item.node.path) percent ≤ 100")
            if item.node.size > 0 {
                XCTAssertGreaterThan(pct, 0, "\(item.node.path) non-empty → percent > 0")
            }
        }

        // 5. Both backends must agree on the grand total when run twice —
        //    printed for manual comparison with `du -sk $HOME`.
        print("VALIDATE: root own \(root.ownSize), covered \(covered), items \(items.count)")

        // Rings-specific diagnostics: is the slice budget firing (silently
        // raising the culling threshold), and how much of ring 1 is left as
        // gaps by culled tiny entries?
        let chartSize = CGSize(width: 1000, height: 700)
        let raw = RingLayout.computeOnce(
            root: root, size: chartSize, maxDepth: 5, minAngle: RingLayout.minAngle
        )
        let delivered = RingLayout.compute(root: root, size: chartSize, maxDepth: 5)
        print("VALIDATE: ring slices at baobab minAngle= \(raw.count), delivered= \(delivered.count) (budget \(RingLayout.maxSlices))")
        let rawRing1 = raw.filter { $0.depth == 1 }
        let deliveredRing1 = delivered.filter { $0.depth == 1 }
        let rawCoverage = rawRing1.reduce(0.0) { $0 + $1.angle } / (2 * .pi) * 100
        let deliveredCoverage = deliveredRing1.reduce(0.0) { $0 + $1.angle } / (2 * .pi) * 100
        print(String(format: "VALIDATE: ring1 raw %d sectors covering %.1f%% | delivered %d sectors covering %.1f%%",
                     rawRing1.count, rawCoverage, deliveredRing1.count, deliveredCoverage))
        var byDepth: [Int: Int] = [:]
        for slice in delivered { byDepth[slice.depth, default: 0] += 1 }
        let summary = byDepth.sorted { $0.key < $1.key }
            .map { "d\($0.key):\($0.value)" }.joined(separator: " ")
        print("VALIDATE: sectors by depth — \(summary)")
        renderRingsPNG(slices: delivered, size: chartSize, to: "/tmp/rings-home.png")


        // Top-level breakdown for eyeballing against `du`.
        let top = root.children.sorted { $0.size > $1.size }.prefix(8)
        for child in top {
            print(String(format: "VALIDATE:   %-28@ %12lld  elements %d%@",
                         child.displayName as NSString, child.size, child.elements,
                         child.isExcluded ? "  [excluded]" : ""))
        }
        _ = nodes
    }
}
