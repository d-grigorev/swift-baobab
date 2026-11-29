import Darwin
import Foundation

enum ScannerError: Error, Equatable {
    case notADirectory(String)
    case cancelled
    /// The filesystem stopped answering: too many directory opens blocked
    /// (protected containers, wedged system daemons).
    case stalled
}

struct ScanOutcome {
    let root: ScanNode
    /// Whether the reported sizes are allocated (on-disk) sizes. When false the UI
    /// shows the "Files may take more space than shown" banner.
    let showAllocatedSize: Bool
    /// Deepest directory level found in the tree (root is 0).
    let maxDepth: Int
    let totalSize: Int64
    let totalElements: Int
    let totalFiles: Int
    let totalDirectories: Int
    /// Wall time spent enumerating directories (metadata reads); the rest of the
    /// scan time is node bookkeeping + recursion.
    let enumerateNanos: UInt64
}

/// Thread-safe cancellation flag shared between the Swift concurrency world and
/// the blocking filesystem walk running on a dispatch queue.
final class CancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func check() throws {
        if isCancelled { throw ScannerError.cancelled }
    }
}

/// Walks a directory tree on a background queue, publishing updates so the UI
/// can show partial results while the scan runs.
///
/// Behavior mirrors baobab's `Scanner`:
/// - symlinks and special files (sockets, devices, …) are ignored;
/// - hard links are counted only once;
/// - subdirectories on another device are skipped (mount points are not crossed);
/// - configured "locations to ignore" are listed but not descended into;
/// - sizes prefer allocated size, falling back to logical size per file.
///
/// Enumeration uses `getattrlistbulk(2)` (one syscall batch per directory
/// instead of a `lstat` per file) with a Foundation fallback for filesystems
/// that don't support it.
final class DirectoryScanner: @unchecked Sendable {
    struct Options {
        /// Use allocated (on-disk) size when available, like baobab does.
        var useAllocatedSize: Bool = true
        /// Do not cross into mount points found below the scan root.
        var excludeMountPoints: Bool = true
        /// Standardized file paths that must not be scanned.
        var excludedPaths: Set<String> = []
        /// Enumerate with `getattrlistbulk(2)` where available (disable to force
        /// the Foundation path — also useful to rule it out when debugging).
        var preferBulk = true

        init(
            useAllocatedSize: Bool = true,
            excludeMountPoints: Bool = true,
            excludedPaths: Set<String> = [],
            preferBulk: Bool = true
        ) {
            self.useAllocatedSize = useAllocatedSize
            self.excludeMountPoints = excludeMountPoints
            self.excludedPaths = excludedPaths
            self.preferBulk = preferBulk
        }
    }

    /// Aggregated totals of a finished directory.
    struct FinalTotals {
        let size: Int64
        let allocatedSize: Int64
        let elements: Int
        let timeModified: Date?
        let hasError: Bool
    }

    enum PendingEvent {
        case attach(parent: ScanNode, child: ScanNode)
        case finalize(node: ScanNode, totals: FinalTotals)

        func apply() {
            switch self {
            case .attach(let parent, let child):
                parent.appendChild(child)
            case .finalize(let node, let totals):
                node.applyFinalTotals(
                    size: totals.size,
                    allocatedSize: totals.allocatedSize,
                    elements: totals.elements,
                    timeModified: totals.timeModified,
                    hasError: totals.hasError
                )
            }
        }
    }

    /// Applies events on the main thread, accumulating totals corrections in a
    /// plain map and flushing them once per pass.
    ///
    /// Why: folding a child's size into *every ancestor* per event means four
    /// observable property sets per ancestor per event — a measured ~64k
    /// observation invalidations per chunk, which dominated the main thread
    /// during scans. Accumulating into a map costs plain arithmetic; the flush
    /// touches each affected node exactly once per pass, so SwiftUI sees an
    /// consistent tree at every render boundary.
    final class EventApplier {
        private struct Delta {
            var size = Int64(0)
            var allocated = Int64(0)
            var elements = 0
            var mtime: Date?
        }

        private var pending: [ObjectIdentifier: (node: ScanNode, delta: Delta)] = [:]

        func apply(_ event: PendingEvent) {
            switch event {
            case .attach(let parent, let child):
                parent.appendChild(child)
                let delta = Delta(
                    size: child.size,
                    allocated: child.allocatedSize,
                    elements: child.elements,
                    mtime: child.timeModified
                )
                accumulate(from: parent, delta: delta)

            case .finalize(let node, let totals):
                // Bring the node up to date with its own children first…
                flushEntry(for: node)
                let preSize = node.size
                let preAllocated = node.allocatedSize
                let preElements = node.elements
                let preMTime = node.timeModified

                node.applyFinalTotals(
                    size: totals.size,
                    allocatedSize: totals.allocatedSize,
                    elements: totals.elements,
                    timeModified: totals.timeModified,
                    hasError: totals.hasError
                )

                // …then correct the ancestors by exactly the jump.
                if let parent = node.parent {
                    let correction = Delta(
                        size: totals.size - preSize,
                        allocated: totals.allocatedSize - preAllocated,
                        elements: totals.elements - preElements,
                        mtime: Self.later(preMTime, totals.timeModified) == preMTime ? nil : totals.timeModified
                    )
                    accumulate(from: parent, delta: correction)
                }
            }
        }

        /// Applies all accumulated deltas. Call once at the end of each pass.
        func flush() {
            for entry in pending.values {
                entry.node.applyDelta(
                    size: entry.delta.size,
                    allocatedSize: entry.delta.allocated,
                    elements: entry.delta.elements,
                    timeModified: entry.delta.mtime
                )
            }
            pending.removeAll(keepingCapacity: true)
        }

        /// Discards without applying (rescan reset).
        func reset() {
            pending.removeAll(keepingCapacity: false)
        }

        private func accumulate(from start: ScanNode, delta: Delta) {
            var node: ScanNode? = start
            while let current = node {
                let id = ObjectIdentifier(current)
                var entry = pending[id] ?? (node: current, delta: Delta())
                entry.delta.size += delta.size
                entry.delta.allocated += delta.allocated
                entry.delta.elements += delta.elements
                entry.delta.mtime = Self.later(entry.delta.mtime, delta.mtime)
                pending[id] = entry
                node = current.parent
            }
        }

        private func flushEntry(for node: ScanNode) {
            guard let entry = pending.removeValue(forKey: ObjectIdentifier(node)) else { return }
            node.applyDelta(
                size: entry.delta.size,
                allocatedSize: entry.delta.allocated,
                elements: entry.delta.elements,
                timeModified: entry.delta.mtime
            )
        }

        private static func later(_ a: Date?, _ b: Date?) -> Date? {
            switch (a, b) {
            case (nil, let other?): other
            case (let one?, nil): one
            case (let one?, let other?): max(one, other)
            case (nil, nil): nil
            }
        }
    }

    /// A batch of updates taken from the scan thread; apply it on the main actor.
    /// Application is cursor-based so a batch can be consumed in bounded chunks:
    /// every event is applied exactly once, in order.
    struct DrainResult {
        let root: ScanNode?
        let totalSize: Int64
        let totalElements: Int
        let totalFiles: Int
        let totalDirectories: Int
        let showAllocatedSize: Bool?
        private(set) var events: [PendingEvent]
        private var nextIndex = 0
        private let applier = EventApplier()

        init(
            root: ScanNode?,
            totalSize: Int64,
            totalElements: Int,
            totalFiles: Int,
            totalDirectories: Int,
            showAllocatedSize: Bool?,
            events: [PendingEvent]
        ) {
            self.root = root
            self.totalSize = totalSize
            self.totalElements = totalElements
            self.totalFiles = totalFiles
            self.totalDirectories = totalDirectories
            self.showAllocatedSize = showAllocatedSize
            self.events = events
        }

        var remainingEvents: Int { events.count - nextIndex }

        /// Applies every remaining event.
        mutating func apply() {
            _ = apply(maxEvents: .max)
        }

        /// Applies at most `maxEvents` events (in order, exactly once) and
        /// flushes the accumulated totals deltas before returning, so the tree
        /// invariants hold at every call boundary.
        mutating func apply(maxEvents: Int) -> Int {
            var applied = 0
            while nextIndex < events.count, applied < maxEvents {
                applier.apply(events[nextIndex])
                nextIndex += 1
                applied += 1
            }
            applier.flush()
            return applied
        }
    }

    let rootURL: URL
    let options: Options

    // MARK: Shared with the drain (lock protected)

    private let lock = NSLock()
    private var pendingEvents: [PendingEvent] = []
    private var pendingRoot: ScanNode?
    private var pendingShowAllocatedSize: Bool?
    private var totalSize: Int64 = 0
    private var totalElements = 0
    private var totalFiles = 0
    private var totalDirectories = 0

    // MARK: Scan-thread state (only touched while walking)

    private var deepest = 0
    private var enumerateNanos: UInt64 = 0
    private var rootDevice: UInt32 = 0
    private var inodeDedup = Set<InodeKey>()
    private var identifierDedup = Set<String>()
    private var rootVolume: AnyObject?
    private let fileManager = FileManager.default

    // MARK: Guarded enumeration state

    /// The scan walk itself runs on a dedicated low-priority serial queue so it
    /// never competes with the UI on the shared GCD pool.
    private static let scanQueue = DispatchQueue(label: "baobab.scan", qos: .utility)

    /// Directory reads run on this queue behind a deadline: on macOS, `open()`
    /// on certain protected paths (app containers, wedged containermanagerd)
    /// can block indefinitely, and one blocked directory must never hang the
    /// whole scan. Concurrent so an abandoned (blocked) read never queues up
    /// the next one; low priority so reads stay below UI work.
    private static let readerQueue = DispatchQueue(
        label: "baobab.reader",
        qos: .utility,
        attributes: .concurrent
    )
    private static let readTimeout: TimeInterval = 3.0
    private static let maxAbandonedReads = 16

    private let guardLock = NSLock()
    private var bulkDisabled = false
    private var abandonedReads = 0

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .fileAllocatedSizeKey,
        .contentModificationDateKey,
        .nameKey,
        .localizedNameKey,
        .volumeIdentifierKey,
        .fileResourceIdentifierKey,
        .linkCountKey
    ]

    init(rootURL: URL, options: Options = Options()) {
        self.rootURL = rootURL
        self.options = options
    }

    // MARK: - Entry point

    func run() async throws -> ScanOutcome {
        resetState()
        let box = CancelBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ScanOutcome, Error>) in
                Self.scanQueue.async {
                    do {
                        continuation.resume(returning: try self.scanTree(box))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Takes everything published so far. Call regularly from the main actor to
    /// stream partial results into the UI.
    func drain() -> DrainResult {
        lock.lock()
        let events = pendingEvents
        pendingEvents = []
        let root = pendingRoot
        pendingRoot = nil
        let showAllocated = pendingShowAllocatedSize
        let size = totalSize
        let count = totalElements
        let files = totalFiles
        let dirs = totalDirectories
        lock.unlock()
        return DrainResult(
            root: root,
            totalSize: size,
            totalElements: count,
            totalFiles: files,
            totalDirectories: dirs,
            showAllocatedSize: showAllocated,
            events: events
        )
    }

    private func resetState() {
        lock.lock()
        pendingEvents = []
        pendingRoot = nil
        pendingShowAllocatedSize = nil
        totalSize = 0
        totalElements = 0
        totalFiles = 0
        totalDirectories = 0
        lock.unlock()

        deepest = 0
        enumerateNanos = 0
        rootDevice = 0
        inodeDedup = []
        identifierDedup = []
        bulkDisabled = false
        rootVolume = nil
    }

    private final class ResultBox<T>: @unchecked Sendable {
        var value: T?
    }

    struct GuardedResult<T> {
        let value: T?
        /// The operation never completed within the deadline.
        let timedOut: Bool
        /// Too many operations have timed out: the scan should abort.
        let exceeded: Bool
    }

    /// Runs `operation` with a deadline. On timeout the operation keeps running
    /// parked in the background; its result is dropped.
    func guarded<T>(
        timeout: TimeInterval = DirectoryScanner.readTimeout,
        _ operation: @escaping () -> T?
    ) -> GuardedResult<T> {
        let box = ResultBox<T>()
        let semaphore = DispatchSemaphore(value: 0)
        Self.readerQueue.async {
            box.value = operation()
            semaphore.signal()
        }

        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            guardLock.lock()
            abandonedReads += 1
            let exceeded = abandonedReads >= Self.maxAbandonedReads
            guardLock.unlock()
            return GuardedResult(value: nil, timedOut: true, exceeded: exceeded)
        }
        return GuardedResult(value: box.value, timedOut: false, exceeded: false)
    }

    private func isBulkDisabled() -> Bool {
        guardLock.lock()
        defer { guardLock.unlock() }
        return bulkDisabled
    }

    private func disableBulk() {
        guardLock.lock()
        bulkDisabled = true
        guardLock.unlock()
    }

    /// Enumerates one directory with the bulk fast path (when available) and a
    /// Foundation fallback — both deadline-guarded. Returns nil when the
    /// directory could not be read.
    private func enumerateDirectory(at path: String) throws -> [Entry]? {
        if options.preferBulk && !isBulkDisabled() {
            let result = guarded { [self] in bulkEntries(at: path) }
            if result.exceeded { throw ScannerError.stalled }
            if result.timedOut {
                // The open itself is wedged; Foundation would block on it too.
                return nil
            }
            if let entries = result.value {
                return entries
            }
            // fall through: bulk failed (unsupported/malformed/permissions)
        }

        let result = guarded { [self] in foundationEntries(at: path) }
        if result.exceeded { throw ScannerError.stalled }
        if result.timedOut { return nil }
        return result.value
    }

    // MARK: - Scan

    private func scanTree(_ box: CancelBox) throws -> ScanOutcome {
        try box.check()

        let rootPath = rootURL.path
        var statInfo = stat()
        guard stat(rootPath, &statInfo) == 0 else {
            throw ScannerError.notADirectory(rootPath)
        }
        guard statInfo.st_mode & 0xF000 == 0x4000 /* S_IFDIR */ else {
            throw ScannerError.notADirectory(rootPath)
        }

        let ownLogical = statInfo.st_size
        let ownAllocated = statInfo.st_blocks * 512
        let ownChosen = chooseSize(logical: ownLogical, allocated: ownAllocated)
        let rootMTime = Date(
            timeIntervalSince1970: Double(statInfo.st_mtimespec.tv_sec)
                + Double(statInfo.st_mtimespec.tv_nsec) / 1_000_000_000
        )
        let showAllocated = options.useAllocatedSize && ownAllocated > 0

        rootDevice = UInt32(bitPattern: statInfo.st_dev)
        if options.excludeMountPoints {
            rootVolume = (try? rootURL.resourceValues(forKeys: [.volumeIdentifierKey]))?
                .volumeIdentifier
                .map { $0 as AnyObject }
        }

        let rootNode = ScanNode(
            name: rootURL.lastPathComponent,
            displayName: rootURL.lastPathComponent,
            path: rootPath,
            isDirectory: true,
            size: ownChosen,
            allocatedSize: ownAllocated,
            elements: 1,
            timeModified: rootMTime
        )

        lock.lock()
        pendingRoot = rootNode
        pendingShowAllocatedSize = showAllocated
        totalSize += ownChosen
        totalElements += 1
        totalDirectories += 1
        lock.unlock()

        let rootTotals = try fill(
            node: rootNode,
            path: rootPath,
            depth: 0,
            box: box
        )
        enqueueFinalize(rootNode, totals: rootTotals)

        lock.lock()
        let size = totalSize
        let count = totalElements
        lock.unlock()

        lock.lock()
        let files = totalFiles
        let dirs = totalDirectories
        lock.unlock()

        return ScanOutcome(
            root: rootNode,
            showAllocatedSize: showAllocated,
            maxDepth: deepest,
            totalSize: size,
            totalElements: count,
            totalFiles: files,
            totalDirectories: dirs,
            enumerateNanos: enumerateNanos
        )
    }

    /// Measures one directory: publishes its children as they are found and
    /// returns its final aggregated totals.
    private func fill(
        node: ScanNode,
        path: String,
        depth: Int,
        box: CancelBox
    ) throws -> FinalTotals {
        try box.check()
        deepest = max(deepest, depth)

        let enumerateStart = DispatchTime.now().uptimeNanoseconds
        let entries = try enumerateDirectory(at: path)
        enumerateNanos &+= DispatchTime.now().uptimeNanoseconds &- enumerateStart
        let scanError = entries == nil
        let list = entries ?? []

        var sumSize = node.size
        var sumAllocated = node.allocatedSize
        var sumElements = node.elements
        var maxMTime = node.timeModified

        // Phase 1: attach every direct child immediately (own size only) so the
        // whole level exists up front and everything unmeasured lives in
        // attached-but-incomplete nodes — the chart's "Scanning…" lump.
        var pendingDirs: [(node: ScanNode, path: String)] = []
        pendingDirs.reserveCapacity(8)

        for entry in list {
            try box.check()
            if options.excludeMountPoints && entry.isForeignMount {
                continue
            }

            let childPath = path + "/" + entry.name
            let chosen = chooseSize(logical: entry.logical, allocated: entry.allocated)

            if entry.isDirectory {
                let excluded = options.excludedPaths.contains(childPath)
                let child = ScanNode(
                    name: entry.name,
                    displayName: entry.displayName ?? entry.name,
                    path: childPath,
                    isDirectory: true,
                    size: chosen,
                    allocatedSize: entry.allocated,
                    elements: 1,
                    timeModified: entry.modified,
                    isExcluded: excluded
                )
                publish(.attach(parent: node, child: child), bytes: chosen)

                if excluded {
                    // Complete at creation: it will never be descended into.
                    sumSize += chosen
                    sumAllocated += entry.allocated
                    sumElements += 1
                    maxMTime = Self.later(maxMTime, entry.modified)
                } else {
                    pendingDirs.append((child, childPath))
                }
            } else if entry.isRegularFile {
                deepest = max(deepest, depth + 1)

                // Hard-link de-duplication: count each inode once.
                if let key = entry.inodeKey {
                    if !inodeDedup.insert(key).inserted { continue }
                } else if let token = entry.dedupToken, (entry.linkCount ?? 0) > 1 {
                    if !identifierDedup.insert(token).inserted { continue }
                }

                let child = ScanNode(
                    name: entry.name,
                    displayName: entry.displayName ?? entry.name,
                    path: childPath,
                    isDirectory: false,
                    size: chosen,
                    allocatedSize: entry.allocated,
                    elements: 1,
                    timeModified: entry.modified
                )
                publish(.attach(parent: node, child: child), bytes: chosen)

                sumSize += chosen
                sumAllocated += entry.allocated
                sumElements += 1
                maxMTime = Self.later(maxMTime, entry.modified)
            }
        }

        // Phase 2: measure each attached directory's subtree.
        for pending in pendingDirs {
            let childTotals = try fill(
                node: pending.node,
                path: pending.path,
                depth: depth + 1,
                box: box
            )
            enqueueFinalize(pending.node, totals: childTotals)

            sumSize += childTotals.size
            sumAllocated += childTotals.allocatedSize
            sumElements += childTotals.elements
            maxMTime = Self.later(maxMTime, childTotals.timeModified)
        }

        return FinalTotals(
            size: sumSize,
            allocatedSize: sumAllocated,
            elements: sumElements,
            timeModified: maxMTime,
            hasError: scanError
        )
    }

    // MARK: - Publishing

    private func publish(_ event: PendingEvent, bytes: Int64) {
        lock.lock()
        pendingEvents.append(event)
        totalSize += bytes
        totalElements += 1
        if case .attach(_, let child) = event {
            if child.isDirectory {
                totalDirectories += 1
            } else {
                totalFiles += 1
            }
        }
        lock.unlock()
    }

    private func enqueueFinalize(_ node: ScanNode, totals: FinalTotals) {
        lock.lock()
        pendingEvents.append(.finalize(node: node, totals: totals))
        lock.unlock()
    }

    // MARK: - Entry extraction

    private struct Entry {
        let name: String
        let displayName: String?
        let isDirectory: Bool
        let isRegularFile: Bool
        let logical: Int64
        let allocated: Int64
        let modified: Date?
        let isForeignMount: Bool
        let inodeKey: InodeKey?
        let linkCount: Int?
        let dedupToken: String?
    }

    private func chooseSize(logical: Int64, allocated: Int64) -> Int64 {
        if options.useAllocatedSize {
            return allocated > 0 ? allocated : logical
        }
        return logical
    }

    private static func later(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case (nil, let other?): other
        case (let one?, nil): one
        case (let one?, let other?): max(one, other)
        case (nil, nil): nil
        }
    }

    /// Fast path: bulk metadata for a whole directory in a few syscalls.
    private func bulkEntries(at path: String) -> [Entry]? {
        guard options.preferBulk, !bulkDisabled else { return nil }

        var reader = BulkStat()
        switch reader.readEntries(ofDirectoryAt: path) {
        case .success(let entries):
            return entries.compactMap { entry in
                let isDir = entry.kind == .directory
                let isRegular = entry.kind == .regularFile
                if !isDir && !isRegular { return nil } // symlinks and special files

                return Entry(
                    name: entry.name,
                    displayName: nil, // raw name is what APFS shows
                    isDirectory: isDir,
                    isRegularFile: isRegular,
                    logical: entry.size,
                    allocated: entry.allocatedSize,
                    modified: entry.modified,
                    isForeignMount: options.excludeMountPoints && entry.device != rootDevice,
                    inodeKey: isRegular
                        ? InodeKey(device: entry.device, inode: entry.inode)
                        : nil,
                    linkCount: nil,
                    dedupToken: nil
                )
            }
        case .failure(.unsupported):
            // The filesystem doesn't implement getattrlistbulk: give up for good.
            disableBulk()
            return nil
        case .failure:
            return nil
        }
    }

    /// Fallback: Foundation enumeration with per-entry resource values.
    private func foundationEntries(at path: String) -> [Entry]? {
        let url = URL(fileURLWithPath: path)
        guard let children = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(Self.keys),
            options: []
        ) else {
            return nil
        }

        var entries: [Entry] = []
        entries.reserveCapacity(children.count)

        for childURL in children {
            guard let values = try? childURL.resourceValues(forKeys: Self.keys) else {
                continue
            }
            if values.isSymbolicLink == true { continue }

            let isDir = values.isDirectory == true
            let isRegular = values.isRegularFile == true
            if !isDir && !isRegular { continue }

            var isForeign = false
            if options.excludeMountPoints,
               let rootVolume,
               let volume = values.volumeIdentifier.map({ $0 as AnyObject }) {
                isForeign = !volume.isEqual(rootVolume)
            }

            entries.append(Entry(
                name: values.name ?? childURL.lastPathComponent,
                displayName: values.localizedName,
                isDirectory: isDir,
                isRegularFile: isRegular,
                logical: Int64(values.fileSize ?? 0),
                allocated: Int64(values.fileAllocatedSize ?? 0),
                modified: values.contentModificationDate,
                isForeignMount: isForeign,
                inodeKey: nil,
                linkCount: values.linkCount,
                dedupToken: values.fileResourceIdentifier.map { String(describing: $0) }
            ))
        }
        return entries
    }
}
