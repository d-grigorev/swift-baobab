import Foundation
import Observation

/// One running or finished analysis: a location, its scan task and all view state
/// derived from it (display root, selection, sorting, zoom level).
@MainActor
@Observable
final class ScanSession {
    enum Phase: Equatable {
        case scanning
        case finished
        case failed(String)
    }

    let location: Location
    let options: DirectoryScanner.Options

    private(set) var phase: Phase = .scanning
    private(set) var root: ScanNode?
    /// The node currently re-rooting charts, header and tree list.
    var displayRoot: ScanNode?

    var scannedSize: Int64 = 0
    var scannedElements = 0
    /// Processed-entry counters for the scan progress overlay.
    var scannedFiles = 0
    var scannedDirectories = 0
    var showAllocatedSize = true

    var sort = SortState(key: .size, ascending: false)
    var selection: ScanNode?
    /// Chart depth: number of rings / treemap levels (1...5, like baobab).
    var zoomDepth = 5

    /// Part of the chart layout-cache key: advances on the 1 Hz tick while
    /// scanning, and on structural changes afterwards (trash, final catch-up).
    var chartEpoch = 0

    /// Bumped whenever events are applied; version for the sorted-children memo.
    private var treeVersion = 0

    /// Events taken from the scanner but not yet applied (chunked draining).
    private var leftoverEvents: [DirectoryScanner.PendingEvent] = []
    private var leftoverIndex = 0
    private var sortedCache: [ObjectIdentifier: (sort: SortState, version: Int, result: [ScanNode])] = [:]

    private static let maxEventsPerPass = 2_000
    private static let maxNanosPerPass: UInt64 = 8_000_000

    var isScanning: Bool { phase == .scanning }
    var isFinished: Bool { phase == .finished }
    /// True once the scan root exists — the tree and charts stream in from here.
    var hasRoot: Bool { root != nil }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private let onFailure: (String) -> Void

    init(
        location: Location,
        options: DirectoryScanner.Options,
        onFailure: @escaping (String) -> Void
    ) {
        self.location = location
        self.options = options
        self.onFailure = onFailure
    }

    func start() {
        cancel()
        phase = .scanning
        scannedSize = 0
        scannedElements = 0
        scannedFiles = 0
        scannedDirectories = 0
        showAllocatedSize = true
        root = nil
        displayRoot = nil
        selection = nil
        leftoverEvents = []
        leftoverIndex = 0
        sortedCache = [:]

        let scanner = DirectoryScanner(rootURL: location.url, options: options)

        // Stream partial results into the observable tree while scanning.
        drainTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.applyDrain(scanner.drain())
                try? await Task.sleep(for: .milliseconds(100))
            }
        }

        task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let outcome = try await scanner.run()
                guard !Task.isCancelled else { return }

                self.applyDrain(scanner.drain())
                self.root = outcome.root
                if self.displayRoot == nil {
                    self.displayRoot = outcome.root
                }
                self.showAllocatedSize = outcome.showAllocatedSize
                // Adopt the real depth unless the user zoomed while scanning.
                if self.zoomDepth == 5 {
                    self.zoomDepth = min(max(outcome.maxDepth, 1), 5)
                }
                self.phase = .finished
                // Guarantee one final chart rebuild even when the last drain
                // was applied without leftovers.
                self.chartEpoch += 1
                self.drainTask?.cancel()
                self.drainTask = nil
                ScanNotifications.notifyCompleted(folderName: self.location.name)
            } catch ScannerError.cancelled {
                // Silently ignore: navigating back cancels the scan.
            } catch {
                guard !Task.isCancelled else { return }
                let message: String
                switch error {
                case ScannerError.notADirectory(let path):
                    message = "“\((path as NSString).lastPathComponent)” is not a valid folder"
                case ScannerError.stalled:
                    message = "The filesystem stopped responding to the scan"
                default:
                    message = "Could not scan folder"
                }
                self.phase = .failed(message)
                self.drainTask?.cancel()
                self.drainTask = nil
                self.onFailure(message)
            }
        }
    }

    /// Applies one drain batch with a bounded main-thread budget: metadata
    /// (progress totals, scan root) always lands immediately, events are applied
    /// in chunks of `maxEventsPerPass`/`maxNanosPerPass`, and any backlog
    /// continues on the next runloop tick so rendering never starves.
    private func applyDrain(_ result: DirectoryScanner.DrainResult) {
        scannedSize = result.totalSize
        scannedElements = result.totalElements
        scannedFiles = result.totalFiles
        scannedDirectories = result.totalDirectories
        if let showAllocated = result.showAllocatedSize {
            showAllocatedSize = showAllocated
        }
        // The tree/chart surface only when the scan finishes — while
        // scanning, the spinner + counters are the progress UI. Events keep
        // applying below (nothing observes the nodes mid-scan, so it's pure
        // arithmetic) and the completion handler sets root/displayRoot, which
        // makes the full tree appear instantly.
        if phase != .scanning, let newRoot = result.root, root == nil {
            root = newRoot
            if displayRoot == nil {
                displayRoot = newRoot
            }
        }

        if !result.events.isEmpty {
            compactLeftovers()
            leftoverEvents.append(contentsOf: result.events)
        }
        guard !leftoverEvents.isEmpty else { return }

        let applied = applyEventChunk()
        if applied > 0 {
            treeVersion += 1
            // Post-scan catch-up passes must invalidate the chart cache.
            if phase != .scanning {
                chartEpoch += 1
            }
        }
        scheduleLeftoverFlushIfNeeded()
    }

    private func flushLeftoverEvents() {
        guard !leftoverEvents.isEmpty else { return }
        let applied = applyEventChunk()
        if applied > 0 {
            treeVersion += 1
            if phase != .scanning {
                chartEpoch += 1
            }
        }
        scheduleLeftoverFlushIfNeeded()
    }

    private func scheduleLeftoverFlushIfNeeded() {
        guard !leftoverEvents.isEmpty else { return }
        // Next runloop tick: lets SwiftUI render between chunks.
        DispatchQueue.main.async { [weak self] in
            self?.flushLeftoverEvents()
        }
    }

    private func compactLeftovers() {
        guard leftoverIndex > 0 else { return }
        leftoverEvents.removeFirst(leftoverIndex)
        leftoverIndex = 0
    }

    /// Applies events until a time or count budget is spent. Returns the number
    /// applied (always in original order, each exactly once).
    private func applyEventChunk() -> Int {
        let start = DispatchTime.now().uptimeNanoseconds
        var applied = 0
        while leftoverIndex < leftoverEvents.count {
            leftoverEvents[leftoverIndex].apply()
            leftoverIndex += 1
            applied += 1
            if applied >= Self.maxEventsPerPass { break }
            if applied % 128 == 0,
               DispatchTime.now().uptimeNanoseconds &- start >= Self.maxNanosPerPass {
                break
            }
        }
        if leftoverIndex >= leftoverEvents.count {
            leftoverEvents.removeAll(keepingCapacity: true)
            leftoverIndex = 0
        }
        return applied
    }

    func rescan() {
        start()
    }

    func cancel() {
        task?.cancel()
        task = nil
        drainTask?.cancel()
        drainTask = nil
    }

    // MARK: - Navigation

    func reroot(to node: ScanNode) {
        guard node !== displayRoot else { return }
        displayRoot = node
        selection = nil
    }

    func goUp() {
        if let parent = displayRoot?.parent {
            reroot(to: parent)
        }
    }

    var canGoUp: Bool { displayRoot?.parent != nil }

    // MARK: - Chart zoom (baobab's max_depth, clamped to 1...5)

    var canZoomIn: Bool { zoomDepth > 1 && isFinished }
    var canZoomOut: Bool { zoomDepth < 5 && isFinished }

    func zoomIn() {
        guard canZoomIn else { return }
        zoomDepth -= 1
    }

    func zoomOut() {
        guard canZoomOut else { return }
        zoomDepth += 1
    }

    // MARK: - Sorting and actions

    func sortedChildren(of node: ScanNode) -> [ScanNode] {
        // Sorting is only interesting for nodes with ≥2 children (all rows the
        // outline actually expands); memoize the rest per (node, sort, version).
        if node.children.count < 2 { return node.children }

        let id = ObjectIdentifier(node)
        if let cached = sortedCache[id], cached.sort == sort, cached.version == treeVersion {
            return cached.result
        }
        let result = Self.sorted(node.children, by: sort)
        sortedCache[id] = (sort, treeVersion, result)
        return result
    }

    static func sorted(_ nodes: [ScanNode], by state: SortState) -> [ScanNode] {
        nodes.sorted { lhs, rhs in
            let result: ComparisonResult
            switch state.key {
            case .name:
                result = lhs.displayName.localizedStandardCompare(rhs.displayName)
            case .size:
                result = lhs.size == rhs.size ? .orderedSame : (lhs.size < rhs.size ? .orderedAscending : .orderedDescending)
            case .contents:
                result = lhs.elements == rhs.elements ? .orderedSame : (lhs.elements < rhs.elements ? .orderedAscending : .orderedDescending)
            case .modified:
                let l = lhs.timeModified ?? .distantPast
                let r = rhs.timeModified ?? .distantPast
                result = l == r ? .orderedSame : (l < r ? .orderedAscending : .orderedDescending)
            }
            guard result != .orderedSame else { return false }
            return state.ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    /// Children sorted largest first, the order both charts use.
    nonisolated static func chartChildren(of node: ScanNode) -> [ScanNode] {
        node.children.sorted { $0.size > $1.size }
    }

    func trash(_ node: ScanNode) {
        guard let parent = node.parent else { return }
        try? FileManager.default.trashItem(at: node.url, resultingItemURL: nil)
        parent.removeChild(node)
        if selection === node { selection = nil }
        chartEpoch += 1
    }
}

enum SortKey: String, CaseIterable, Identifiable {
    case name
    case size
    case contents
    case modified

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "Folder"
        case .size: "Size"
        case .contents: "Contents"
        case .modified: "Modified"
        }
    }
}

struct SortState: Equatable {
    var key: SortKey
    var ascending: Bool

    func toggling(_ key: SortKey) -> SortState {
        if self.key == key {
            return SortState(key: key, ascending: !ascending)
        }
        switch key {
        case .name: return SortState(key: key, ascending: true)
        case .size, .contents, .modified: return SortState(key: key, ascending: false)
        }
    }
}
