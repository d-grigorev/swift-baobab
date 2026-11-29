import SwiftUI

/// The hierarchical file tree (baobab's Gtk.ColumnView with a tree list model):
/// sortable columns, single click re-roots, disclosure triangles to expand.
struct OutlineListView: View {
    let session: ScanSession

    var body: some View {
        List(selection: Binding(
            get: { session.selection },
            set: { session.selection = $0 }
        )) {
            if let root = session.displayRoot {
                OutlineNodeView(
                    nodes: session.sortedChildren(of: root),
                    session: session,
                    depth: 0
                )
            }
        }
        .listStyle(.inset)
        .focusable()
        .focusEffectDisabled()
        .overlay {
            emptyOverlay
        }
        .onKeyPress(.leftArrow) { handleCollapseKey() }
        .onKeyPress(.rightArrow) { handleExpandKey() }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if session.isFinished,
           let root = session.displayRoot,
           root.children.isEmpty {
            ContentUnavailableView(
                root.isExcluded ? "Location Ignored" : "No Contents",
                systemImage: root.isExcluded ? "eye.slash" : "folder",
                description: Text(root.isExcluded
                    ? "This location is in your list of places to ignore."
                    : "This folder contains no analyzable files.")
            )
        }
    }

    // MARK: - Keyboard

    private func handleCollapseKey() -> KeyPress.Result {
        guard let node = session.selection else { return .ignored }
        if node.isExpanded {
            node.isExpanded = false
            return .handled
        }
        if let parent = node.parent, parent !== session.displayRoot {
            session.selection = parent
            return .handled
        }
        return .ignored
    }

    private func handleExpandKey() -> KeyPress.Result {
        guard let node = session.selection, node.canReroot else { return .ignored }
        if node.isExpanded {
            if let first = session.sortedChildren(of: node).first {
                session.selection = first
                return .handled
            }
            return .ignored
        }
        node.isExpanded = true
        return .handled
    }
}

private struct OutlineNodeView: View {
    let nodes: [ScanNode]
    let session: ScanSession
    let depth: Int

    var body: some View {
        ForEach(nodes) { node in
            FileRowView(node: node, depth: depth, session: session)
                .tag(node)

            if node.isExpanded && !node.children.isEmpty {
                OutlineNodeView(
                    nodes: session.sortedChildren(of: node),
                    session: session,
                    depth: depth + 1
                )
            }
        }
    }
}

/// One row: indentation, disclosure triangle, share-of-parent bar, icon, name
/// and the Size / Contents / Modified columns.
struct FileRowView: View {
    let node: ScanNode
    let depth: Int
    let session: ScanSession

    private var isSelected: Bool { session.selection === node }

    var body: some View {
        HStack(spacing: 6) {
            if depth > 0 {
                Color.clear
                    .frame(width: CGFloat(depth) * FileColumns.indent)
            }

            disclosureButton

            FractionCellView(fraction: node.percent / 100)

            Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 14)

            Text(node.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
                .strikethrough(node.isExcluded, color: .secondary)

            Spacer(minLength: 8)

            Text(Format.size(node.size))
                .frame(width: FileColumns.size, alignment: .trailing)

            Text(Format.items(node.elements))
                .foregroundStyle(.secondary)
                .frame(width: FileColumns.contents, alignment: .trailing)

            Text(Format.modified(node.timeModified))
                .foregroundStyle(.secondary)
                .frame(width: FileColumns.modified, alignment: .trailing)
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.vertical, 2)
        .foregroundStyle(isSelected ? Color.primary : Color.primary)
        .contentShape(Rectangle())
        .onTapGesture {
            session.selection = node
            if node.canReroot {
                session.reroot(to: node)
            }
        }
        .contextMenu { rowMenu }
    }

    private var disclosureButton: some View {
        Button {
            node.isExpanded.toggle()
        } label: {
            Image(systemName: node.isExpanded ? "chevron.down" : "chevron.right")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 12)
        }
        .buttonStyle(.plain)
        .opacity(node.canReroot ? 1 : 0)
        .disabled(!node.canReroot)
        .help(node.isExpanded ? "Collapse" : "Expand")
    }

    @ViewBuilder
    private var rowMenu: some View {
        if node.canReroot {
            Button {
                session.reroot(to: node)
            } label: {
                Label("Open in Chart", systemImage: "arrow.up.forward.app")
            }

            if node.isExpanded {
                Button { node.isExpanded = false } label: { Label("Collapse", systemImage: "chevron.up") }
            } else {
                Button { node.isExpanded = true } label: { Label("Expand", systemImage: "chevron.down") }
            }

            Divider()
        }

        Button {
            AppKitShim.openInFinder(node.url)
        } label: {
            Label("Open in Finder", systemImage: "folder")
        }

        Button {
            AppKitShim.copyToPasteboard(node.url.path)
        } label: {
            Label("Copy Path to Clipboard", systemImage: "doc.on.doc")
        }

        Divider()

        Button(role: .destructive) {
            session.trash(node)
        } label: {
            Label("Move to Trash", systemImage: "trash")
        }
        .disabled(node.isRoot || session.isScanning)
    }
}

/// The "xx.xx%" bar at the start of every row (baobab's ProgressCell).
struct FractionCellView: View {
    let fraction: Double

    private var clamped: Double { min(max(fraction, 0), 1) }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.secondary.opacity(0.15))

                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color.accentColor.opacity(0.4))
                    .frame(width: proxy.size.width * clamped)

                Text(Format.percent(clamped))
                    .font(.caption2)
                    .monospacedDigit()
                    .padding(.trailing, 4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(width: FileColumns.fraction, height: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(clamped * 100)) percent of parent folder")
    }
}
