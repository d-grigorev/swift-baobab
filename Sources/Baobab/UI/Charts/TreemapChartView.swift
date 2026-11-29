import SwiftUI

/// Squarified slice-and-dice treemap with alternating orientation, ported from
/// baobab's `Treemap` widget.
///
/// Geometry is memoized in ``ChartLayoutCache`` keyed by
/// (root, size, zoom, epoch): hover and redraws reuse rectangles, and while a
/// scan runs the epoch advances only once per second.
struct TreemapChartView: View {
    let session: ScanSession
    /// See RingsChartView: a value parameter, never an observed binding read.
    let hoveredNode: ScanNode?
    @Binding var hover: ChartHover?

    @State private var layout = ChartLayoutCache()

    var body: some View {
        // Tracked reads at the top of the body (see RingsChartView).
        let root = session.displayRoot
        let zoom = session.zoomDepth
        let epoch = session.chartEpoch

        GeometryReader { proxy in
            let size = proxy.size
            let items = layout.rects(root: root, size: size, zoom: zoom, epoch: epoch)

            Canvas { context, _ in
                draw(context: &context, items: items, size: size, hovered: hoveredNode)
            }
            .modifier(ChartInteraction(
                session: session,
                hitTest: { point in
                    TreemapLayout.hitTest(items, point: point)
                },
                hover: $hover
            ))
            .accessibilityElement()
            .accessibilityLabel("Treemap chart")
            .accessibilityValue(accessibilityDescription(items))
        }
    }

    private func accessibilityDescription(_ items: [RectSlice]) -> String {
        guard let root = session.displayRoot else { return "" }
        return "Size \(Format.size(root.size)), \(items.count) visible folders"
    }

    private func draw(
        context: inout GraphicsContext,
        items: [RectSlice],
        size: CGSize,
        hovered: ScanNode?
    ) {
        for item in items {
            let highlighted = item.node === hovered

            let rect = item.rect
            let paintedWidth = item.depth % 2 != 0
                ? rect.width - TreemapLayout.padding
                : rect.width
            let paintedHeight = item.depth % 2 != 0
                ? rect.height
                : rect.height - TreemapLayout.padding

            let painted = CGRect(
                x: rect.minX,
                y: rect.minY,
                width: max(paintedWidth, 1),
                height: max(paintedHeight, 1)
            )

            var position: Double = 0
            if size.width > 0, size.height > 0 {
                position = item.depth % 2 != 0
                    ? Double(painted.minX / size.width) * 200
                    : Double(painted.minY / size.height) * 200
            }
            let base = ChartPalette.color(
                relPosition: position,
                depth: item.depth,
                highlighted: highlighted
            )
            let color = item.isMeasuring ? ChartPalette.measuring(base, highlighted: highlighted) : base

            context.fill(Path(painted.insetBy(dx: 1, dy: 1)), with: .color(color))
            context.stroke(Path(painted), with: .color(Color.canvasBackground), lineWidth: 1)

            if item.showLabel {
                drawLabel(context: &context, item: item, painted: painted)
            }
        }
    }

    private func drawLabel(context: inout GraphicsContext, item: RectSlice, painted: CGRect) {
        let name = item.node.displayName
        guard ChartText.fits(name, width: painted.width - 8),
              ChartText.estimatedHeight() < painted.height - 8
        else { return }

        context.draw(
            Text(name)
                .font(.caption2)
                .foregroundStyle(item.isMeasuring ? Color.secondary : Color.primary),
            at: CGPoint(x: painted.midX, y: painted.midY),
            anchor: .center
        )
    }
}
