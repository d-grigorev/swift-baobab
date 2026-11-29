import SwiftUI

/// Sunburst chart: root disc in the middle with one ring per depth level.
///
/// Geometry is memoized in ``ChartLayoutCache`` keyed by
/// (root, size, zoom, epoch): hover and redraws reuse slices, and while a scan
/// runs the epoch advances only once per second (see `ChartContainerView`).
struct RingsChartView: View {
    let session: ScanSession
    /// The hovered sector as a *value*: the body must not read the hover
    /// binding itself (an observed read would re-evaluate the whole chart on
    /// every mouse move instead of only when the target changes).
    let hoveredNode: ScanNode?
    @Binding var hover: ChartHover?

    @State private var layout = ChartLayoutCache()

    var body: some View {
        // Tracked reads at the top of the body: any of these changing must
        // re-render the chart (reading them only inside GeometryReader/Canvas
        // would risk missed invalidations).
        let root = session.displayRoot
        let zoom = session.zoomDepth
        let epoch = session.chartEpoch

        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let slices = layout.rings(root: root, size: size, zoom: zoom, epoch: epoch)

            Canvas { context, _ in
                draw(context: &context, slices: slices, center: center, hovered: hoveredNode)
            }
            .modifier(ChartInteraction(
                session: session,
                hitTest: { point in
                    RingLayout.hitTest(slices, point: point, center: center)
                },
                hover: $hover
            ))
            .accessibilityElement()
            .accessibilityLabel("Rings chart")
            .accessibilityValue(accessibilityDescription(slices))
        }
    }

    private func accessibilityDescription(_ slices: [RingSlice]) -> String {
        guard let root = session.displayRoot else { return "" }
        return "Size \(Format.size(root.size)), \(slices.count) visible folders"
    }

    private func draw(
        context: inout GraphicsContext,
        slices: [RingSlice],
        center: CGPoint,
        hovered: ScanNode?
    ) {
        for slice in slices {
            let highlighted = slice.node === hovered

            if slice.depth == 0 {
                drawRoot(context: &context, slice: slice, center: center, highlighted: highlighted)
            } else {
                drawSector(context: &context, slice: slice, center: center, highlighted: highlighted)
            }
        }
    }

    private func drawRoot(
        context: inout GraphicsContext,
        slice: RingSlice,
        center: CGPoint,
        highlighted: Bool
    ) {
        let radius = slice.outerRadius
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let ellipse = Path(ellipseIn: rect)

        context.fill(
            ellipse,
            with: .color(ChartPalette.color(relPosition: 0, depth: 0, highlighted: highlighted))
        )
        context.stroke(ellipse, with: .color(Color.secondary.opacity(0.4)), lineWidth: 1)

        // Size label in the middle of the central disc (baobab draws it there too).
        let label = Format.size(slice.size)
        if ChartText.fits(label, width: radius * 1.7) {
            context.draw(
                Text(label)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary),
                at: center,
                anchor: .center
            )
        }
    }

    private func drawSector(
        context: inout GraphicsContext,
        slice: RingSlice,
        center: CGPoint,
        highlighted: Bool
    ) {
        let path = annulusPath(slice: slice, center: center)
        let base = ChartPalette.color(
            relPosition: slice.relPosition,
            depth: slice.depth,
            highlighted: highlighted
        )
        // In-progress directories keep their palette hue, dimmed until final.
        let color = slice.isMeasuring ? ChartPalette.measuring(base, highlighted: highlighted) : base

        context.fill(path, with: .color(color))
        context.stroke(path, with: .color(Color.canvasBackground), lineWidth: 1)

        if slice.continued {
            // The "there is more beyond this ring" edge arc.
            context.stroke(
                edgePath(slice: slice, center: center),
                with: .color(Color.secondary.opacity(0.7)),
                lineWidth: 3
            )
        }
    }

    // MARK: - Geometry

    /// Annular sector built from two native arcs (replaces the point-sampled
    /// polygon that cost up to 720 vertices per sector).
    ///
    /// Direction note (empirically verified — SwiftUI `Path.addArc` has the
    /// OPPOSITE `clockwise` convention from `CGPath.addArc`): with
    /// `clockwise: false` the sweep goes from startAngle *up* to endAngle in
    /// the y-down space. Getting this backwards made every sector sweep its
    /// complement with broken winding — the "wrong data" in the rings chart.
    private func annulusPath(slice: RingSlice, center: CGPoint) -> Path {
        var path = Path()
        guard slice.angle > 0, slice.outerRadius > 0 else { return path }

        let start = Angle.radians(slice.startAngle)
        let end = Angle.radians(slice.startAngle + slice.angle)
        let inner = CGFloat(slice.innerRadius)
        let outer = CGFloat(slice.outerRadius)

        if slice.angle >= Double.pi * 2 {
            // Full ring (root sector): outer circle forward, inner backward.
            path.addArc(center: center, radius: outer, startAngle: .radians(0), endAngle: .radians(.pi * 2), clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: .radians(.pi * 2), endAngle: .radians(0), clockwise: true)
        } else {
            path.addArc(center: center, radius: outer, startAngle: start, endAngle: end, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        }
        path.closeSubpath()
        return path
    }

    private func edgePath(slice: RingSlice, center: CGPoint) -> Path {
        var path = Path()
        let start = slice.startAngle + 0.004
        let end = slice.startAngle + slice.angle - 0.004
        guard end > start else { return path }

        path.addArc(
            center: center,
            radius: CGFloat(slice.outerRadius + 4),
            startAngle: .radians(start),
            endAngle: .radians(end),
            clockwise: false
        )
        return path
    }
}
