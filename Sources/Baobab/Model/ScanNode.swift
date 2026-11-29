import Foundation
import Observation

/// A single entry of a scan: a file or a directory, with its aggregated size.
///
/// Nodes are created top-down as the scanner discovers them and attached to the
/// observable tree in batches, so the UI can show a folder (and its current
/// totals) while the scan is still running.
///
/// **Running totals:** a node starts at its *own* size (`ownSize`). Size
/// corrections stream up through ``EventApplier``'s per-chunk delta map, so
/// after every applied chunk `size == ownSize + Σ children.size` for every
/// attached node — the invariant that lets the chart draw truthful proportions
/// mid-scan — while observation invalidations stay per-node instead of
/// per-event-per-ancestor.
@Observable
final class ScanNode {
    /// Stable identity for `ForEach`/`List` selection.
    @ObservationIgnored let id = UUID()

    let name: String
    let displayName: String
    /// Filesystem path. `url` is built on demand — scans create nodes by the
    /// hundred thousand, and URLs are only needed for menu actions.
    let path: String
    let isDirectory: Bool
    /// True for "locations to ignore": listed, never descended into.
    let isExcluded: Bool

    /// This node's own contribution (its inode size), excluding children.
    let ownSize: Int64

    /// Total size: own size plus all attached descendants, live while scanning,
    /// exact once finalized.
    private(set) var size: Int64
    private(set) var allocatedSize: Int64
    /// Entries in this subtree (including itself), live while scanning.
    private(set) var elements: Int
    /// Own mtime, raised to the newest descendant mtime when available.
    private(set) var timeModified: Date?
    /// The directory could not be read.
    private(set) var hasError: Bool

    /// Files and excluded folders are complete at creation; a directory flips
    /// to true when the scanner finalizes it (post-order ⇒ the whole subtree
    /// below is exact).
    private(set) var isFinalized: Bool

    private(set) var children: [ScanNode] = []
    /// Outline disclosure state.
    var isExpanded = false

    @ObservationIgnored weak var parent: ScanNode?

    init(
        name: String,
        displayName: String,
        path: String,
        isDirectory: Bool,
        size: Int64,
        allocatedSize: Int64,
        elements: Int,
        timeModified: Date?,
        hasError: Bool = false,
        isExcluded: Bool = false
    ) {
        self.name = name
        self.displayName = displayName
        self.path = path
        self.isDirectory = isDirectory
        self.ownSize = size
        self.size = size
        self.allocatedSize = allocatedSize
        self.elements = elements
        self.timeModified = timeModified
        self.hasError = hasError
        self.isExcluded = isExcluded
        self.isFinalized = !isDirectory || isExcluded
    }

    var url: URL { URL(fileURLWithPath: path) }

    /// Percentage of the parent's size (100 for a root node). Live while the
    /// parent is still being measured.
    var percent: Double {
        guard let parent, parent.size > 0 else { return 100 }
        return 100 * Double(size) / Double(parent.size)
    }

    var isRoot: Bool { parent == nil }
    var canReroot: Bool { !children.isEmpty }

    var depth: Int {
        var result = 0
        var ancestor = parent
        while let current = ancestor {
            result += 1
            ancestor = current.parent
        }
        return result
    }

    /// Ancestors from the outermost root down to this node (inclusive).
    var lineage: [ScanNode] {
        var chain: [ScanNode] = []
        var node: ScanNode? = self
        while let current = node {
            chain.append(current)
            node = current.parent
        }
        return chain.reversed()
    }

    // MARK: - Streaming mutations (main actor only)

    /// Structurally attaches a child. Totals are folded in via
    /// ``EventApplier`` in bulk (once per applied chunk) — doing it per event
    /// here would fire four observable mutations per ancestor per event and
    /// drown the main thread in observation invalidations.
    func appendChild(_ child: ScanNode) {
        child.parent = self
        children.append(child)
    }

    /// Applies an accumulated totals delta (called once per chunk per node).
    func applyDelta(size: Int64, allocatedSize: Int64, elements: Int, timeModified: Date?) {
        self.size += size
        self.allocatedSize += allocatedSize
        self.elements += elements
        applyMTime(timeModified)
    }

    /// Applies the final aggregated totals once a directory has been measured
    /// and flips `isFinalized`. Any correction to the ancestors travels through
    /// ``EventApplier``'s delta map, not through per-event walks.
    func applyFinalTotals(
        size: Int64,
        allocatedSize: Int64,
        elements: Int,
        timeModified: Date?,
        hasError: Bool
    ) {
        self.size = size
        self.allocatedSize = allocatedSize
        self.elements = elements
        self.timeModified = timeModified
        self.hasError = hasError
        self.isFinalized = true
    }

    private func applyMTime(_ mtime: Date?) {
        guard let mtime else { return }
        if let current = timeModified {
            if mtime > current { timeModified = mtime }
        } else {
            timeModified = mtime
        }
    }

    /// Pure structural replacement (synthetic/test trees). Does *not* fold the
    /// children's totals into this node — callers pass final totals themselves.
    func setChildren(_ newChildren: [ScanNode]) {
        children = newChildren
        for child in newChildren {
            child.parent = self
        }
    }

    /// Used by Move to Trash: the node disappears from the list; ancestor size
    /// totals stay as measured (baobab behaves the same way).
    func removeChild(_ child: ScanNode) {
        children.removeAll { $0 === child }
    }

    func index(of child: ScanNode) -> Int? {
        children.firstIndex { $0 === child }
    }
}

extension ScanNode: Identifiable, Hashable {
    static func == (lhs: ScanNode, rhs: ScanNode) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
