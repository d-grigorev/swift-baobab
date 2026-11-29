import SwiftUI

/// Breadcrumb path bar in the toolbar: click an ancestor to re-root there.
struct PathBarView: View {
    let session: ScanSession

    private static let maxVisible = 6

    var body: some View {
        Group {
            if let root = session.displayRoot {
                let lineage = root.lineage
                let hiddenCount = max(lineage.count - Self.maxVisible, 0)
                let shown = lineage.suffix(Self.maxVisible)

                HStack(spacing: 1) {
                    if hiddenCount > 0 {
                        Button {
                            session.reroot(to: lineage[hiddenCount - 1])
                        } label: {
                            Text("…")
                        }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.secondary)

                        chevron
                    }

                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, node in
                        if index > 0 {
                            chevron
                        }
                        Button {
                            session.reroot(to: node)
                        } label: {
                            Text(node.displayName)
                                .fontWeight(index == shown.count - 1 ? .semibold : .regular)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(index == shown.count - 1 ? Color.primary : Color.secondary)
                        .help(node.url.path)
                    }
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: 700)
            } else {
                Text(session.location.name)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 700)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .disabled(session.displayRoot == nil)
        .opacity(session.isScanning ? 0.8 : 1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 1)
    }
}
