import SwiftUI

/// Column widths shared between the header row and the tree rows.
enum FileColumns {
    static let size: CGFloat = 96
    static let contents: CGFloat = 76
    static let modified: CGFloat = 84
    static let fraction: CGFloat = 84
    static let indent: CGFloat = 14
}

/// Top of the sidebar: sortable column headers (like baobab's FolderDisplay
/// column view header) plus a one-row table for the current folder — clicking
/// that row moves one level up.
struct FolderHeaderView: View {
    let session: ScanSession
    let sort: Binding<SortState>

    var body: some View {
        VStack(spacing: 0) {
            columnHeaders
            Divider()
            currentFolderRow
            Divider()
        }
        .background(Color.controlBackground)
    }

    private var columnHeaders: some View {
        HStack(spacing: 4) {
            headerButton(.name)
                .frame(maxWidth: .infinity, alignment: .leading)

            headerButton(.size)
                .frame(width: FileColumns.size, alignment: .trailing)

            headerButton(.contents)
                .frame(width: FileColumns.contents, alignment: .trailing)

            headerButton(.modified)
                .frame(width: FileColumns.modified, alignment: .trailing)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func headerButton(_ key: SortKey) -> some View {
        Button {
            sort.wrappedValue = sort.wrappedValue.toggling(key)
        } label: {
            HStack(spacing: 2) {
                Text(key.title)
                if sort.wrappedValue.key == key {
                    Image(systemName: sort.wrappedValue.ascending ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                }
            }
            .lineLimit(1)
        }
        .buttonStyle(.plain)
        .help("Sort by \(key.title)")
    }

    private var currentFolderRow: some View {
        Button {
            session.goUp()
        } label: {
            HStack(spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.up")
                        .font(.caption)
                        .foregroundStyle(session.canGoUp ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 12)

                    Text(folderTitle)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 8)
                }

                Text(sizeText)
                    .frame(width: FileColumns.size, alignment: .trailing)
                Text(contentsText)
                    .frame(width: FileColumns.contents, alignment: .trailing)
                    .foregroundStyle(.secondary)
                Text(modifiedText)
                    .frame(width: FileColumns.modified, alignment: .trailing)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .monospacedDigit()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!session.canGoUp)
        .help("Go to Parent Folder")
    }

    private var folderTitle: String {
        if let root = session.displayRoot {
            return root.displayName
        }
        return session.location.name
    }

    private var sizeText: String {
        if let root = session.displayRoot {
            return Format.size(root.size)
        }
        return Format.size(session.scannedSize)
    }

    private var contentsText: String {
        if let root = session.displayRoot {
            return Format.items(root.elements)
        }
        return Format.items(session.scannedElements)
    }

    private var modifiedText: String {
        if let root = session.displayRoot {
            return Format.modified(root.timeModified)
        }
        return "—"
    }
}
