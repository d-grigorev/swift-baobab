import CoreGraphics
import Foundation
import SwiftUI

/// One chartable piece of a directory's contents.
enum ChartSegments {
    struct Item {
        let node: ScanNode
        let size: Int64

        /// The directory is still being measured: rendered dimmed so
        /// un-scanned space stays visible as a class of segments (the
        /// spinner + counts capsule carries the global progress) while the
        /// full tree structure remains on screen during the scan.
        var isMeasuring: Bool { !node.isFinalized }
    }

    /// All children, largest first. Children are never aggregated: during a
    /// scan an in-progress branch renders with its measured-so-far size and
    /// brightens to full color as it finalizes — collapsing them into one
    /// chunk (the earlier design) emptied the deep rings while scanning.
    static func items(of node: ScanNode) -> [Item] {
        node.children
            .sorted { $0.size > $1.size }
            .map { Item(node: $0, size: $0.size) }
    }
}

/// One annular sector of the rings chart.
struct RingSlice {
    let node: ScanNode
    /// Segment size in bytes.
    let size: Int64
    let depth: Int
    /// Radians, measured from the positive x axis, growing clockwise (y-down).
    let startAngle: Double
    let angle: Double
    let innerRadius: Double
    let outerRadius: Double
    /// True for items on the outermost visible ring that have deeper children.
    let continued: Bool
    /// Color position, ported from baobab's `start_angle / π * 99`.
    let relPosition: Double

    var isMeasuring: Bool { !node.isFinalized }
}

/// One rectangle of the treemap.
struct RectSlice {
    let node: ScanNode
    let size: Int64
    let depth: Int
    let rect: CGRect
    let showLabel: Bool

    var isMeasuring: Bool { !node.isFinalized }
}

// MARK: - Rings chart layout

enum RingLayout {
    /// Sectors narrower than this (radians) are skipped.
    ///
    /// baobab uses 0.03 (≈0.48% of the parent), but angles shrink
    /// *multiplicatively* down the tree — a folder that is 10% of its parent
    /// renders fine at ring 1 yet falls below 0.03 by ring 3, which left the
    /// deep rings nearly empty. Arcs are native `addArc` paths now, so the
    /// floor can be 15× smaller: deep rings render their real structure while
    /// sub-pixel slivers stay out.
    static let minAngle = 0.002
    static let margin: CGFloat = 8
    /// Hard cap on rendered sectors per redraw: pathological trees (huge
    /// breadth) raise the culling threshold until the budget is met, keeping
    /// any single Canvas redraw bounded (15k native-arc sectors ≈ tens of ms).
    static let maxSlices = 15_000

    static func compute(root: ScanNode?, size: CGSize, maxDepth: Int) -> [RingSlice] {
        var result = computeOnce(root: root, size: size, maxDepth: maxDepth, minAngle: minAngle)
        if result.count > maxSlices {
            // One adaptive retry only: slice count scales roughly inversely with
            // the culling threshold, so raise it by the overshoot factor.
            // (An iterative loop here re-sorts the whole tree per step and
            // became the main-thread hot spot on its own.)
            let overshoot = Double(result.count) / Double(maxSlices)
            let raised = min(minAngle * overshoot, 0.6)
            if raised > minAngle {
                result = computeOnce(root: root, size: size, maxDepth: maxDepth, minAngle: raised)
            }
        }
        return result
    }

    static func computeOnce(
        root: ScanNode?,
        size: CGSize,
        maxDepth: Int,
        minAngle: Double
    ) -> [RingSlice] {
        guard let root, size.width > 32, size.height > 32 else { return [] }

        let maxRadius = min(size.width, size.height) / 2 - margin
        guard maxRadius > 8 else { return [] }

        let thickness = Double(maxRadius) / Double(maxDepth + 1)
        let centerSpan = Double.pi * 2

        var slices: [RingSlice] = [
            RingSlice(
                node: root,
                size: root.size,
                depth: 0,
                startAngle: 0,
                angle: centerSpan,
                innerRadius: 0,
                outerRadius: thickness,
                continued: false,
                relPosition: 0
            )
        ]

        func addChildren(_ node: ScanNode, depth: Int, start: Double, span: Double) {
            guard depth <= maxDepth, node.size > 0 else { return }
            let total = Double(node.size)
            var relStart = 0.0

            for item in ChartSegments.items(of: node) {
                let rel = Double(item.size) / total * 100
                let childStart = start + span * relStart / 100
                let childSpan = span * rel / 100
                relStart += rel

                guard childSpan >= minAngle else { continue }

                slices.append(
                    RingSlice(
                        node: item.node,
                        size: item.size,
                        depth: depth,
                        startAngle: childStart,
                        angle: childSpan,
                        innerRadius: Double(depth) * thickness,
                        outerRadius: Double(depth + 1) * thickness,
                        continued: depth == maxDepth && item.node.canReroot,
                        relPosition: childStart / Double.pi * 99
                    )
                )

                addChildren(item.node, depth: depth + 1, start: childStart, span: childSpan)
            }
        }

        addChildren(root, depth: 1, start: 0, span: centerSpan)
        return slices
    }

    /// Deepest-first point lookup (the outermost ring wins, like GTK's reverse iteration).
    static func hitTest(_ slices: [RingSlice], point: CGPoint, center: CGPoint) -> ScanNode? {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let radius = (dx * dx + dy * dy).squareRoot()
        var angle = atan2(dy, dx)
        if angle < 0 { angle += Double.pi * 2 }

        for slice in slices.reversed() {
            guard radius >= slice.innerRadius, radius <= slice.outerRadius else { continue }
            if slice.angle >= Double.pi * 2 { return slice.node }
            guard angle >= slice.startAngle, angle <= slice.startAngle + slice.angle else { continue }
            return slice.node
        }
        return nil
    }
}

// MARK: - Treemap layout

enum TreemapLayout {
    static let padding: CGFloat = 6
    static let minWidth: CGFloat = 3
    static let minHeight: CGFloat = 3

    static func compute(root: ScanNode?, size: CGSize, maxDepth: Int) -> [RectSlice] {
        guard let root, size.width > 10, size.height > 10 else { return [] }
        var items: [RectSlice] = []
        layout(
            root,
            depth: 0,
            parentRect: .null,
            relStart: 0,
            relSize: 100,
            size: size,
            maxDepth: maxDepth,
            into: &items
        )
        return items
    }

    /// Rectangle for one child segment (alternating slice-and-dice by depth).
    private static func childRect(parentRect: CGRect, depth: Int, relStart: Double, relSize: Double) -> CGRect {
        let p = padding
        if depth % 2 != 0 {
            let width = parentRect.width - p
            return CGRect(
                x: parentRect.minX + relStart * width / 100 + p,
                y: parentRect.minY + p,
                width: width * relSize / 100,
                height: parentRect.height - p * 3
            )
        } else {
            let height = parentRect.height - p
            return CGRect(
                x: parentRect.minX + p,
                y: parentRect.minY + relStart * height / 100 + p,
                width: parentRect.width - p * 3,
                height: height * relSize / 100
            )
        }
    }

    @discardableResult
    private static func layout(
        _ node: ScanNode,
        depth: Int,
        parentRect: CGRect,
        relStart: Double,
        relSize: Double,
        size: CGSize,
        maxDepth: Int,
        into items: inout [RectSlice]
    ) -> Bool {
        guard depth <= maxDepth else { return false }

        let p = padding
        let rect: CGRect
        if depth == 0 {
            rect = CGRect(
                x: -p / 2, y: -p / 2,
                width: size.width + p * 2, height: size.height + p * 2
            )
        } else {
            rect = childRect(parentRect: parentRect, depth: depth, relStart: relStart, relSize: relSize)
        }

        if depth > 0, rect.width - p < minWidth || rect.height - p < minHeight {
            return false
        }

        var subs: [RectSlice] = []
        if depth < maxDepth, node.size > 0 {
            let total = Double(node.size)
            var rel = 0.0
            for item in ChartSegments.items(of: node) {
                let frac = Double(item.size) / total * 100
                layout(
                    item.node,
                    depth: depth + 1,
                    parentRect: rect,
                    relStart: rel,
                    relSize: frac,
                    size: size,
                    maxDepth: maxDepth,
                    into: &subs
                )
                rel += frac
            }
        }

        items.append(RectSlice(node: node, size: node.size, depth: depth, rect: rect, showLabel: subs.isEmpty))
        items.append(contentsOf: subs)
        return true
    }

    static func hitTest(_ items: [RectSlice], point: CGPoint) -> ScanNode? {
        for item in items.reversed() where item.rect.contains(point) {
            return item.node
        }
        return nil
    }
}

// MARK: - Colors

/// Port of baobab's `Chart.get_item_color`: six theme colors interpolated along
/// the item's position, darkened with depth, normalized when highlighted.
enum ChartPalette {
    static let baseColors: [Int64] = [
        0xe01b24, // red
        0xff7800, // orange
        0xf6d32d, // yellow
        0x33d17a, // green
        0x3584e4, // blue
        0x9141ac  // purple
    ]

    static let depth0: Int64 = 0xd3d6d1
    static let depth0Highlighted: Int64 = 0xe0e2dd

    static let maxDepth = 5

    static func color(relPosition: Double, depth: Int, highlighted: Bool) -> Color {
        if depth <= 0 {
            return rgb(highlighted ? depth0Highlighted : depth0)
        }

        // Defensive: positions are derived from geometry and should never be
        // non-finite, but a NaN here would trap below.
        guard relPosition.isFinite else {
            return rgb(highlighted ? depth0Highlighted : depth0)
        }

        let position = min(max(relPosition, 0), 199.9)
        let step = 100.0 / 3.0
        let index = min(Int(position / step), baseColors.count - 1)
        let t = min(max((position - Double(index) * step) / step, 0), 1)

        let a = baseColors[index]
        let b = baseColors[(index + 1) % baseColors.count]

        let intensity = 1 - (Double(depth - 1) * 0.3) / Double(maxDepth)

        var r = Double((a >> 16) & 0xff) + (Double((b >> 16) & 0xff) - Double((a >> 16) & 0xff)) * t
        var g = Double((a >> 8) & 0xff) + (Double((b >> 8) & 0xff) - Double((a >> 8) & 0xff)) * t
        var bl = Double(a & 0xff) + (Double(b & 0xff) - Double(a & 0xff)) * t

        r *= intensity
        g *= intensity
        bl *= intensity

        if highlighted {
            let maximum = max(r, max(g, bl))
            if maximum > 0 {
                r = r / maximum * 255
                g = g / maximum * 255
                bl = bl / maximum * 255
            }
        }

        return Color(red: r / 255, green: g / 255, blue: bl / 255)
    }

    /// Dimmed variants for directories that are still being measured — the
    /// palette color at reduced opacity keeps the hue identity while marking
    /// "not final yet".
    static func measuring(_ base: Color, highlighted: Bool) -> Color {
        base.opacity(highlighted ? 0.75 : 0.45)
    }

    private static func rgb(_ value: Int64) -> Color {
        Color(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }
}

// MARK: - Text measurement helper

/// Rough text measurement (no AppKit): used to decide whether a chart label fits.
enum ChartText {
    static func fits(_ text: String, width: CGFloat, fontSize: CGFloat = 11) -> Bool {
        estimatedWidth(text, fontSize: fontSize) <= width
    }

    static func estimatedWidth(_ text: String, fontSize: CGFloat = 11) -> CGFloat {
        CGFloat(text.count) * fontSize * 0.58
    }

    static func estimatedHeight(fontSize: CGFloat = 11) -> CGFloat {
        fontSize * 1.4
    }
}

// MARK: - Layout cache

/// Memoizes chart geometry so hover/resize/redraws reuse slices instead of
/// re-sorting and re-building the whole layout. A plain (non-observable)
/// reference type: mutating it during body evaluation causes no SwiftUI
/// invalidation.
final class ChartLayoutCache {
    private struct Key: Equatable {
        let root: ObjectIdentifier?
        let size: CGSize
        let zoom: Int
        let epoch: Int
    }

    private var ringKey: Key?
    private var rings: [RingSlice] = []
    private var rectKey: Key?
    private var rects: [RectSlice] = []

    func rings(root: ScanNode?, size: CGSize, zoom: Int, epoch: Int) -> [RingSlice] {
        let key = Key(root: root.map(ObjectIdentifier.init), size: size, zoom: zoom, epoch: epoch)
        if let ringKey, ringKey == key { return rings }
        rings = RingLayout.compute(root: root, size: size, maxDepth: zoom)
        ringKey = key
        return rings
    }

    func rects(root: ScanNode?, size: CGSize, zoom: Int, epoch: Int) -> [RectSlice] {
        let key = Key(root: root.map(ObjectIdentifier.init), size: size, zoom: zoom, epoch: epoch)
        if let rectKey, rectKey == key { return rects }
        rects = TreemapLayout.compute(root: root, size: size, maxDepth: zoom)
        rectKey = key
        return rects
    }
}
