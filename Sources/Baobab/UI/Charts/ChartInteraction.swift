import SwiftUI

struct ChartHover: Equatable {
    let node: ScanNode
    let location: CGPoint

    static func == (lhs: ChartHover, rhs: ChartHover) -> Bool {
        lhs.node === rhs.node && lhs.location == rhs.location
    }
}

/// Shared chart interaction: hover highlighting + tooltip anchor, click to
/// re-root (or move up when clicking the current root), pinch to zoom and a
/// context menu matching baobab's chart menu.
struct ChartInteraction: ViewModifier {
    let session: ScanSession
    let hitTest: (CGPoint) -> ScanNode?
    @Binding var hover: ChartHover?

    @State private var magnifyStartDepth: Int?

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    if let node = hitTest(point) {
                        hover = ChartHover(node: node, location: point)
                    } else {
                        hover = nil
                    }
                case .ended:
                    hover = nil
                }
            }
            .onTapGesture {
                guard let node = hover?.node else { return }
                if node === session.displayRoot {
                    session.goUp()
                } else if node.canReroot {
                    session.reroot(to: node)
                }
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if magnifyStartDepth == nil {
                            magnifyStartDepth = session.zoomDepth
                        }
                        let start = Double(magnifyStartDepth ?? session.zoomDepth)
                        let depth = Int((start / max(value.magnification, 0.25)).rounded())
                        session.zoomDepth = min(max(depth, 1), 5)
                    }
                    .onEnded { _ in
                        magnifyStartDepth = nil
                    }
            )
            .contextMenu {
                chartMenu
            }
    }

    @ViewBuilder
    private var chartMenu: some View {
        let node = hover?.node

        Button {
            if let node { AppKitShim.openInFinder(node.url) }
        } label: {
            Label("Open in Finder", systemImage: "folder")
        }
        .disabled(node == nil)

        Button {
            if let node { AppKitShim.copyToPasteboard(node.url.path) }
        } label: {
            Label("Copy Path to Clipboard", systemImage: "doc.on.doc")
        }
        .disabled(node == nil)

        Button(role: .destructive) {
            if let node { session.trash(node) }
        } label: {
            Label("Move to Trash", systemImage: "trash")
        }
        .disabled(node == nil || node?.isRoot == true || node === session.displayRoot || session.isScanning)

        Divider()

        Button {
            session.goUp()
        } label: {
            Label("Move Up Root", systemImage: "arrow.up")
        }
        .disabled(!session.canGoUp)

        Divider()

        Button {
            session.zoomIn()
        } label: {
            Label("Zoom In", systemImage: "minus.magnifyingglass")
        }
        .disabled(!session.canZoomIn)

        Button {
            session.zoomOut()
        } label: {
            Label("Zoom Out", systemImage: "plus.magnifyingglass")
        }
        .disabled(!session.canZoomOut)
    }
}

/// Chart area: rings or treemap plus a floating tooltip for the hovered item.
struct ChartContainerView: View {
    let session: ScanSession
    let chartKind: Binding<ChartKind>

    @State private var hover: ChartHover?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                let hoveredNode = hover?.node

                switch chartKind.wrappedValue {
                case .rings:
                    RingsChartView(session: session, hoveredNode: hoveredNode, hover: $hover)
                case .treemap:
                    TreemapChartView(session: session, hoveredNode: hoveredNode, hover: $hover)
                }

                if let hover {
                    tooltip(for: hover.node)
                        .fixedSize()
                        .position(position(for: hover.location, in: proxy.size))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hover)
        }
        // One-second chart tick while scanning: bumps chartEpoch, which is part
        // of the layout cache key — geometry refreshes at ~1 Hz, not per drain.
        .task(id: session.isScanning) {
            guard session.isScanning else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                session.chartEpoch += 1
            }
        }
        .onChange(of: session.displayRoot) { hover = nil }
        .onChange(of: chartKind.wrappedValue) { hover = nil }
        .onChange(of: session.zoomDepth) { hover = nil }
    }

    private func tooltip(for node: ScanNode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(node.displayName)
                .font(.callout)
                .fontWeight(.medium)
                .lineLimit(1)
                .truncationMode(.middle)
            if node.isFinalized {
                Text("\(Format.size(node.size)) · \(Format.percent(node.percent / 100).trimmingCharacters(in: .whitespaces))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                // Still being measured: show what has been found so far.
                Text("\(Format.size(node.size)) · measuring…")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(.primary)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(radius: 3, y: 1)
    }

    private func position(for point: CGPoint, in size: CGSize) -> CGPoint {
        let estimatedWidth: CGFloat = 240
        let estimatedHeight: CGFloat = 46

        let x = min(
            max(point.x + estimatedWidth / 3, estimatedWidth / 2 + 4),
            max(size.width - estimatedWidth / 2 - 4, estimatedWidth / 2 + 4)
        )
        let y = min(
            max(point.y - 36, estimatedHeight / 2 + 4),
            max(size.height - estimatedHeight / 2 - 4, estimatedHeight / 2 + 4)
        )
        return CGPoint(x: x, y: y)
    }
}
