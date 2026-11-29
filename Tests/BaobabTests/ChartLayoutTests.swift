import CoreGraphics
import XCTest
@testable import Baobab

final class ChartLayoutTests: XCTestCase {
    /// Builds a *finalized* tree (as if the scan had completed): the helper's
    /// `size` is the node's total, which equals `ownSize + Σ children`.
    private func node(
        _ name: String,
        size: Int64,
        children: [ScanNode] = []
    ) -> ScanNode {
        let node = ScanNode(
            name: name,
            displayName: name,
            path: "/\(name)",
            isDirectory: true,
            size: size,
            allocatedSize: size,
            elements: 1 + children.reduce(0) { $0 + $1.elements },
            timeModified: nil
        )
        node.setChildren(children)
        node.applyFinalTotals(
            size: size,
            allocatedSize: size,
            elements: 1 + children.reduce(0) { $0 + $1.elements },
            timeModified: nil,
            hasError: false
        )
        return node
    }

    /// A directory that has *not* been finalized (still being scanned).
    private func scanningNode(_ name: String, ownSize: Int64) -> ScanNode {
        ScanNode(
            name: name,
            displayName: name,
            path: "/\(name)",
            isDirectory: true,
            size: ownSize,
            allocatedSize: ownSize,
            elements: 1,
            timeModified: nil
        )
    }

    /// Attaches children the way the production event applier does (folds
    /// current totals into the parent chain, then flushes once).
    private func attach(_ children: [ScanNode], to parent: ScanNode) {
        let applier = DirectoryScanner.EventApplier()
        for child in children {
            applier.apply(.attach(parent: parent, child: child))
        }
        applier.flush()
    }

    // MARK: - Segments (individual sectors, even mid-scan)

    func testSegmentsListEveryChildLargestFirst() {
        let root = node("root", size: 600, children: [
            node("a", size: 300),
            node("b", size: 200),
            node("c", size: 100)
        ])

        let items = ChartSegments.items(of: root)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map(\.node.name), ["a", "b", "c"], "largest first")
        XCTAssertEqual(items.map(\.size), [300, 200, 100])
        XCTAssertFalse(items.contains { $0.isMeasuring }, "finalized tree has no measuring segments")
    }

    func testSegmentsRenderIncompleteChildrenIndividually() {
        let done = node("done", size: 400)
        let pending = scanningNode("pending", ownSize: 70)
        let parent = scanningNode("parent", ownSize: 30)
        attach([done, pending], to: parent)

        let items = ChartSegments.items(of: parent)
        XCTAssertEqual(items.count, 2, "in-progress children render individually — never aggregated")
        XCTAssertEqual(items[0].node, done)
        XCTAssertFalse(items[0].isMeasuring, "finalized child renders at full color")
        XCTAssertEqual(items[1].node, pending)
        XCTAssertTrue(items[1].isMeasuring, "in-progress child is marked as measuring")
        XCTAssertEqual(items[1].size, pending.size, "measured-so-far size")
    }

    func testSegmentsAlwaysCoverEveryChildWhileScanning() {
        let doneA = node("a", size: 100)
        let doneB = node("b", size: 50)
        let pending1 = scanningNode("p1", ownSize: 10)
        let pending2 = scanningNode("p2", ownSize: 20)
        let parent = scanningNode("parent", ownSize: 5)
        attach([doneA, doneB, pending1, pending2], to: parent)

        let items = ChartSegments.items(of: parent)
        XCTAssertEqual(items.count, 4, "every child, complete or not")
        XCTAssertEqual(items.filter { !$0.isMeasuring }.map(\.size), [100, 50])
        XCTAssertEqual(items.filter { $0.isMeasuring }.map(\.size), [20, 10], "measuring ones sorted by size too")
        let covered = items.reduce(Int64(0)) { $0 + $1.size }
        XCTAssertEqual(covered, parent.size - parent.ownSize, "segments cover the measured subtree exactly")
    }

    // MARK: - Rings

    func testRingChildrenCoverTheCircle() {
        let root = node("root", size: 100, children: [
            node("a", size: 50),
            node("b", size: 30),
            node("c", size: 20)
        ])

        let slices = RingLayout.compute(root: root, size: CGSize(width: 400, height: 400), maxDepth: 5)

        XCTAssertEqual(slices.count, 4) // root disc + three children
        XCTAssertEqual(slices[0].depth, 0)
        XCTAssertEqual(slices[0].angle, .pi * 2, accuracy: 0.0001)

        let children = Array(slices.dropFirst())
        XCTAssertEqual(children.map(\.node.name), ["a", "b", "c"])
        XCTAssertEqual(children[0].startAngle, 0, accuracy: 0.0001)
        XCTAssertEqual(children[0].angle, .pi, accuracy: 0.0001)
        XCTAssertEqual(children[1].startAngle, .pi, accuracy: 0.0001)
        XCTAssertEqual(children[1].angle, .pi * 0.6, accuracy: 0.0001)

        let totalAngle = children.reduce(0.0) { $0 + $1.angle }
        XCTAssertEqual(totalAngle, .pi * 2, accuracy: 0.0001)

        // Ring geometry: children occupy the first ring beyond the center disc.
        for slice in children {
            XCTAssertEqual(slice.depth, 1)
            XCTAssertEqual(slice.outerRadius - slice.innerRadius, slice.outerRadius / 2, accuracy: 0.001)
        }
    }

    func testRingMeasuringChildStillShowsItsStructure() {
        // An in-progress branch must keep its deep structure on screen (the
        // regression the user hit: aggregating incomplete branches emptied
        // rings 2–5 during scans).
        let done = node("done", size: 90)
        let deep = scanningNode("deep", ownSize: 5)
        let pending = scanningNode("pending", ownSize: 10)
        attach([deep], to: pending)

        let root = scanningNode("root", ownSize: 0)
        attach([done, pending], to: root)

        let slices = RingLayout.compute(root: root, size: CGSize(width: 400, height: 400), maxDepth: 5)

        // root disc + done + pending + pending's child (depth 2)
        XCTAssertEqual(slices.count, 4, "the in-progress branch recurses like any other")
        XCTAssertTrue(slices.contains { $0.node.name == "pending" && $0.depth == 1 && $0.isMeasuring })
        XCTAssertTrue(slices.contains { $0.node.name == "deep" && $0.depth == 2 && $0.isMeasuring })
        XCTAssertFalse(slices.contains { $0.node.name == "done" && $0.isMeasuring })
    }

    func testRingMinAngleCulling() {
        let root = node("root", size: 10_000, children: [
            node("big", size: 9_999),
            node("speck", size: 1) // angle ≈ 0.0006 rad < 0.002 floor
        ])

        let slices = RingLayout.compute(root: root, size: CGSize(width: 400, height: 400), maxDepth: 5)
        XCTAssertFalse(slices.contains { $0.node.name == "speck" })
        XCTAssertTrue(slices.contains { $0.node.name == "big" })
    }

    func testRingDepthLimitAndContinuedFlag() {
        let deepest = node("d3", size: 10)
        let d2 = node("d2", size: 10, children: [deepest])
        let d1 = node("d1", size: 10, children: [d2])
        let d0 = node("d0", size: 10, children: [d1])
        let root = node("root", size: 50, children: [d0])

        let slices = RingLayout.compute(root: root, size: CGSize(width: 600, height: 600), maxDepth: 3)

        XCTAssertEqual(slices.map(\.depth).max(), 3)
        XCTAssertEqual(Set(slices.map(\.depth)), Set(0...3))
        XCTAssertFalse(slices.contains { $0.node.name == "d3" }, "items past maxDepth are not drawn")

        // Items on the outermost visible ring with children draw the "continued" arc.
        let outer = slices.filter { $0.depth == 3 }
        XCTAssertFalse(outer.isEmpty)
        XCTAssertTrue(outer.allSatisfy(\.continued))

        let d2Slice = slices.first { $0.node.name == "d2" }
        XCTAssertEqual(d2Slice?.depth, 3)
        XCTAssertEqual(d2Slice?.continued, true)

        let d1Slice = slices.first { $0.node.name == "d1" }
        XCTAssertEqual(d1Slice?.depth, 2)
        XCTAssertEqual(d1Slice?.continued, false)
    }

    func testRingHitTest() {
        let child = node("a", size: 100)
        let root = node("root", size: 100, children: [child])
        let size = CGSize(width: 400, height: 400)
        let slices = RingLayout.compute(root: root, size: size, maxDepth: 5)
        let center = CGPoint(x: 200, y: 200)

        // Center → root disc.
        XCTAssertTrue(RingLayout.hitTest(slices, point: center, center: center) === root)

        // The only child spans the full ring: any point in ring 1 matches.
        let midRadius = slices[0].outerRadius * 1.5
        let point = CGPoint(x: 200 + midRadius, y: 200)
        XCTAssertTrue(RingLayout.hitTest(slices, point: point, center: center) === child)

        // Far outside → no match.
        XCTAssertNil(RingLayout.hitTest(slices, point: CGPoint(x: 10_000, y: 10_000), center: center))
    }

    // MARK: - Treemap

    func testTreemapChildrenStayInsideParent() {
        let children = (0..<4).map { node("c\($0)", size: Int64(($0 + 1) * 100)) }
        let root = node("root", size: 1000, children: children)

        let items = TreemapLayout.compute(root: root, size: CGSize(width: 800, height: 600), maxDepth: 5)
        let rootItem = try! XCTUnwrap(items.first { $0.depth == 0 })

        for item in items where item.depth > 0 {
            XCTAssertTrue(
                rootItem.rect.insetBy(dx: -0.5, dy: -0.5).contains(item.rect),
                "\(item.node.name) escaped the root rectangle"
            )
        }

        // Depth 1 children are laid out left-to-right without overlapping.
        let levelOne = items.filter { $0.depth == 1 }.map(\.rect)
        for (index, rect) in levelOne.enumerated() where index > 0 {
            XCTAssertGreaterThanOrEqual(rect.minX, levelOne[index - 1].maxX - 0.001)
        }
    }

    func testTreemapMeasuringSectorKeepsChildren() {
        let done = node("done", size: 90)
        let deep = scanningNode("deep", ownSize: 5)
        let pending = scanningNode("pending", ownSize: 10)
        attach([deep], to: pending)

        let root = scanningNode("root", ownSize: 0)
        attach([done, pending], to: root)

        let items = TreemapLayout.compute(root: root, size: CGSize(width: 400, height: 300), maxDepth: 5)

        let pendingItem = try! XCTUnwrap(items.first { $0.node.name == "pending" })
        XCTAssertTrue(pendingItem.isMeasuring, "in-progress sector is marked")
        XCTAssertTrue(
            items.contains { $0.node.name == "deep" },
            "in-progress branches keep their children in the treemap too"
        )
        let doneItem = try! XCTUnwrap(items.first { $0.node.name == "done" })
        XCTAssertFalse(doneItem.isMeasuring)
    }

    func testTreemapMinSizeCulling() {
        let children = [
            node("huge", size: 999_999),
            node("tiny", size: 1)
        ]
        let root = node("root", size: 1_000_000, children: children)

        let items = TreemapLayout.compute(root: root, size: CGSize(width: 400, height: 300), maxDepth: 5)
        XCTAssertFalse(items.contains { $0.node.name == "tiny" })
        XCTAssertTrue(items.contains { $0.node.name == "huge" })
    }

    func testTreemapLabelRules() {
        let child = node("leaf", size: 100)
        let root = node("root", size: 100, children: [child])

        let items = TreemapLayout.compute(root: root, size: CGSize(width: 400, height: 300), maxDepth: 5)
        let rootItem = try! XCTUnwrap(items.first { $0.depth == 0 })
        let childItem = try! XCTUnwrap(items.first { $0.depth == 1 })

        XCTAssertFalse(rootItem.showLabel, "a root with visible children hides its label")
        XCTAssertTrue(childItem.showLabel, "a leaf shows its label")
    }

    func testLayoutEmptyWhenNoRootOrTinySize() {
        XCTAssertTrue(RingLayout.compute(root: nil, size: CGSize(width: 400, height: 400), maxDepth: 5).isEmpty)
        XCTAssertTrue(TreemapLayout.compute(root: nil, size: CGSize(width: 400, height: 400), maxDepth: 5).isEmpty)

        let root = node("root", size: 10)
        XCTAssertTrue(RingLayout.compute(root: root, size: .zero, maxDepth: 5).isEmpty)
        XCTAssertTrue(TreemapLayout.compute(root: root, size: .zero, maxDepth: 5).isEmpty)
    }

    // MARK: - Layout cache

    func testLayoutCacheReusesGeometryForSameKey() {
        let root = node("root", size: 100, children: [node("a", size: 100)])
        let cache = ChartLayoutCache()
        let size = CGSize(width: 400, height: 400)

        let first = cache.rings(root: root, size: size, zoom: 5, epoch: 0)
        let second = cache.rings(root: root, size: size, zoom: 5, epoch: 0)
        // Same key → cache hit returns the stored array.
        XCTAssertEqual(first.count, second.count)
        XCTAssertEqual(first.first?.startAngle, second.first?.startAngle)

        // Epoch bump (the 1 Hz tick) → rebuild with the same inputs.
        let third = cache.rings(root: root, size: size, zoom: 5, epoch: 1)
        XCTAssertEqual(third.count, first.count)

        // Zoom change → rebuild with fewer rings.
        let zoomed = cache.rings(root: root, size: size, zoom: 1, epoch: 1)
        XCTAssertEqual(zoomed.map(\.depth).max(), 1)
    }

    // MARK: - Palette

    func testPaletteHandlesExtremePositions() {
        let depths = 0...6
        let positions: [Double] = [-10, 0, 33, 66, 99, 100, 150, 198, 500, .infinity, .nan]

        for depth in depths {
            for position in positions {
                _ = ChartPalette.color(relPosition: position, depth: depth, highlighted: false)
                _ = ChartPalette.color(relPosition: position, depth: depth, highlighted: true)
            }
        }
    }
}
