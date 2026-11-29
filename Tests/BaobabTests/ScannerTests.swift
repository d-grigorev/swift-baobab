import XCTest
@testable import Baobab

final class ScannerTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("baobab-scanner-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @discardableResult
    private func makeFile(_ path: String, size: Int) throws -> URL {
        let url = tempDir.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 0x41, count: size).write(to: url)
        return url
    }

    private func options() -> DirectoryScanner.Options {
        DirectoryScanner.Options(useAllocatedSize: false, excludeMountPoints: true)
    }

    /// Runs a scan and applies the events the scanner published, the way the
    /// session's drain loop does while streaming.
    private func runScan(
        _ url: URL,
        options: DirectoryScanner.Options = .init()
    ) async throws -> ScanOutcome {
        let scanner = DirectoryScanner(rootURL: url, options: options)
        let outcome = try await scanner.run()
        var drainResult = scanner.drain()
        drainResult.apply()
        return outcome
    }

    // MARK: - Structure

    func testTreeStructureAndFileSizes() async throws {
        try makeFile("a/one.txt", size: 100)
        try makeFile("a/two.txt", size: 250)
        try makeFile("b/three.txt", size: 400)

        let outcome = try await runScan(tempDir, options: options())

        let root = outcome.root
        XCTAssertTrue(root.isDirectory)
        XCTAssertEqual(root.children.count, 2)
        XCTAssertEqual(root.elements, 6) // root + a + one + two + b + three

        let a = root.children.first { $0.name == "a" }
        let b = root.children.first { $0.name == "b" }
        XCTAssertNotNil(a)
        XCTAssertNotNil(b)

        XCTAssertEqual(a?.children.count, 2)
        XCTAssertEqual(a?.children.map(\.size).sorted(), [100, 250])
        XCTAssertEqual(b?.children.first?.size, 400)
        XCTAssertEqual(b?.elements, 2)

        // Aggregation: a node's size is its own size plus all children.
        let aNode = try XCTUnwrap(a)
        let bNode = try XCTUnwrap(b)
        XCTAssertGreaterThanOrEqual(aNode.size, 350)
        XCTAssertEqual(
            aNode.size,
            aNode.children.reduce(Int64(0)) { $0 + $1.size } + ownSize(of: aNode)
        )
        XCTAssertEqual(root.size, aNode.size + bNode.size + ownSize(of: root))
    }

    func testPercentagesRelativeToParent() async throws {
        try makeFile("a/one.txt", size: 300)
        try makeFile("b/three.txt", size: 700)

        let outcome = try await runScan(tempDir, options: options())
        let root = outcome.root
        let a = try XCTUnwrap(root.children.first(where: { $0.name == "a" }))
        let b = try XCTUnwrap(root.children.first(where: { $0.name == "b" }))

        XCTAssertEqual(root.percent, 100, accuracy: 0.0001)
        XCTAssertEqual(a.percent, 100 * Double(a.size) / Double(root.size), accuracy: 0.0001)
        XCTAssertEqual(b.percent, 100 * Double(b.size) / Double(root.size), accuracy: 0.0001)
        let expectedSum = 100 * Double(a.size + b.size) / Double(root.size)
        XCTAssertEqual(a.percent + b.percent, expectedSum, accuracy: 0.01)
    }

    func testLineageAndDepth() async throws {
        try makeFile("x/y/z/file.txt", size: 10)

        let outcome = try await runScan(tempDir, options: options())
        let file = try XCTUnwrap(find(outcome.root, "file.txt"))

        XCTAssertEqual(file.depth, 4)
        let lineage = file.lineage
        XCTAssertEqual(lineage.count, 5)
        XCTAssertTrue(lineage.first === outcome.root)
        XCTAssertTrue(lineage.last === file)
        XCTAssertEqual(outcome.maxDepth, 4)
    }

    // MARK: - Edge cases

    func testHardLinksAreCountedOnce() async throws {
        let original = try makeFile("link-target.txt", size: 128)
        let linkURL = tempDir.appendingPathComponent("second-name.txt")
        try FileManager.default.linkItem(at: original, to: linkURL)

        let outcome = try await runScan(tempDir, options: options())
        XCTAssertEqual(
            outcome.root.children.count,
            1,
            "the duplicate hard link should be skipped"
        )
    }

    func testSymlinksAreIgnored() async throws {
        try makeFile("target.txt", size: 64)
        let link = tempDir.appendingPathComponent("a-link")
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: tempDir.appendingPathComponent("target.txt")
        )

        let outcome = try await runScan(tempDir, options: options())
        XCTAssertFalse(outcome.root.children.contains { $0.name == "a-link" })
        XCTAssertEqual(outcome.root.children.count, 1)
        XCTAssertEqual(outcome.root.children.first?.name, "target.txt")
    }

    func testExcludedLocationIsNotDescended() async throws {
        try makeFile("secret/hidden.txt", size: 1000)
        try makeFile("visible.txt", size: 10)

        let secretPath = tempDir.appendingPathComponent("secret").standardizedFileURL.path
        let opts = DirectoryScanner.Options(
            useAllocatedSize: false,
            excludeMountPoints: true,
            excludedPaths: [secretPath]
        )

        let outcome = try await runScan(tempDir, options: opts)
        let secret = try XCTUnwrap(outcome.root.children.first(where: { $0.name == "secret" }))

        XCTAssertTrue(secret.isExcluded)
        XCTAssertTrue(secret.children.isEmpty)
        XCTAssertEqual(outcome.root.children.first { $0.name == "visible.txt" }?.size, 10)
    }

    func testNotADirectoryThrows() async throws {
        let file = try makeFile("plain.txt", size: 4)
        do {
            _ = try await runScan(file, options: options())
            XCTFail("expected ScannerError.notADirectory")
        } catch let ScannerError.notADirectory(path) {
            XCTAssertEqual(path, file.path)
        }
    }

    func testCancellation() async throws {
        for index in 0..<50 {
            try makeFile("f\(index).txt", size: 16)
        }

        let task: Task<ScanOutcome, Error> = Task {
            try await DirectoryScanner(rootURL: self.tempDir, options: self.options()).run()
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
            // expected
        } catch ScannerError.cancelled {
            // also expected
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testAllocatedSizeModeReportsBannerFlag() async throws {
        try makeFile("x.txt", size: 8)

        let logical = try await runScan(tempDir, options: options())
        XCTAssertFalse(logical.showAllocatedSize)
    }

    func testDrainReportsRunningTotals() async throws {
        try makeFile("a.txt", size: 10)
        try makeFile("b.txt", size: 20)

        let scanner = DirectoryScanner(rootURL: tempDir, options: options())
        let outcome = try await scanner.run()
        let drain = scanner.drain()

        XCTAssertGreaterThan(drain.totalElements, 0)
        XCTAssertEqual(drain.totalSize, outcome.totalSize)
        XCTAssertEqual(drain.totalElements, outcome.totalElements)
        XCTAssertNotNil(drain.showAllocatedSize)
    }

    /// The getattrlistbulk fast path must produce the same tree as the
    /// Foundation fallback.
    func testBulkAndFoundationEnumerationAgree() async throws {
        try makeFile("dirs/inner/leaf.txt", size: 1234)
        try makeFile("top.txt", size: 99)
        try makeFile("empty/.keep", size: 1)
        let original = try makeFile("link-me.txt", size: 777)
        try FileManager.default.linkItem(
            at: original,
            to: tempDir.appendingPathComponent("link-copy.txt")
        )
        try FileManager.default.createSymbolicLink(
            at: tempDir.appendingPathComponent("sym"),
            withDestinationURL: original
        )

        let bulk = try await runScan(tempDir, options: options())
        let foundation = try await runScan(
            tempDir,
            options: DirectoryScanner.Options(
                useAllocatedSize: false,
                excludeMountPoints: true,
                preferBulk: false
            )
        )

        XCTAssertEqual(bulk.root.size, foundation.root.size)
        XCTAssertEqual(bulk.root.elements, foundation.root.elements)
        XCTAssertEqual(bulk.maxDepth, foundation.maxDepth)
        XCTAssertEqual(bulk.showAllocatedSize, foundation.showAllocatedSize)

        let bulkChildren = bulk.root.children.sorted { $0.name < $1.name }
        let foundationChildren = foundation.root.children.sorted { $0.name < $1.name }
        XCTAssertEqual(
            bulkChildren.map(\.name),
            foundationChildren.map(\.name),
            "both paths must list the same entries"
        )
        for (left, right) in zip(bulkChildren, foundationChildren) {
            XCTAssertEqual(left.size, right.size, "size mismatch for \(left.name)")
            XCTAssertEqual(left.elements, right.elements, "elements mismatch for \(left.name)")
        }

        // Recurse one level down to compare a subdirectory too.
        let bulkInner = try XCTUnwrap(bulk.root.children.first { $0.name == "dirs" })
        let foundationInner = try XCTUnwrap(foundation.root.children.first { $0.name == "dirs" })
        XCTAssertEqual(bulkInner.size, foundationInner.size)
        XCTAssertEqual(bulkInner.elements, foundationInner.elements)
    }

    func testFileAndDirectoryCountsSplit() async throws {
        try makeFile("a/one.txt", size: 10)
        try makeFile("b/two.txt", size: 20)
        try makeFile("top.txt", size: 30)

        let outcome = try await runScan(tempDir, options: options())

        // Directories: root, a, b. Files: one, two, top.
        XCTAssertEqual(outcome.totalDirectories, 3)
        XCTAssertEqual(outcome.totalFiles, 3)
        XCTAssertEqual(
            outcome.totalFiles + outcome.totalDirectories,
            outcome.totalElements,
            "split counts must sum to the total element count"
        )
    }

    // MARK: - Streaming

    /// The core streaming invariant: at any point during (or after) the drain,
    /// every attached node's size equals its own size plus its *attached*
    /// children's current sizes.
    func testRunningTotalsMatchAttachedChildren() async throws {
        try makeFile("a/one.txt", size: 100)
        try makeFile("a/sub/two.txt", size: 200)
        try makeFile("b/three.txt", size: 300)
        try makeFile("b/four.txt", size: 400)
        try makeFile("c/deep/deeper/five.txt", size: 500)

        let scanner = DirectoryScanner(rootURL: tempDir, options: options())
        let outcome = try await scanner.run()

        var drain = scanner.drain()
        var chunks = 0
        repeat {
            let applied = drain.apply(maxEvents: 3)
            chunks += applied
            assertRunningInvariants(outcome.root)
            if applied == 0 { break }
        } while drain.remainingEvents > 0

        XCTAssertEqual(chunks, drain.events.count, "every event applied exactly once")
        assertRunningInvariants(outcome.root)
        XCTAssertTrue(outcome.root.isFinalized)
    }

    /// Two-phase fill: all of a level's direct children attach before the
    /// scanner descends into any of them.
    func testAllDirectChildrenAttachBeforeDescending() async throws {
        try makeFile("dirA/fileA.txt", size: 10)
        try makeFile("dirB/fileB.txt", size: 20)

        let scanner = DirectoryScanner(rootURL: tempDir, options: options())
        let outcome = try await scanner.run()
        let drain = scanner.drain()

        XCTAssertGreaterThanOrEqual(drain.events.count, 4)

        // The first events are root's children attaching (order of the two is
        // enumeration-dependent); only afterwards come the grandchildren.
        for event in drain.events.prefix(2) {
            guard case .attach(let parent, let child) = event else {
                XCTFail("expected an attach event")
                return
            }
            XCTAssertTrue(parent === outcome.root, "root's children attach first")
            XCTAssertTrue(child.isDirectory)
        }

        let firstFileAttachIndex = drain.events.firstIndex {
            if case .attach(_, let child) = $0 { return !child.isDirectory }
            return false
        }
        XCTAssertNotNil(firstFileAttachIndex)
        XCTAssertGreaterThanOrEqual(firstFileAttachIndex!, 2, "files attach after the level's directories")
    }

    private func assertRunningInvariants(
        _ node: ScanNode,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let childSum = node.children.reduce(Int64(0)) { $0 + $1.size }
        XCTAssertEqual(
            node.size,
            node.ownSize + childSum,
            "size must be ownSize + Σ attached children for \(node.name)",
            file: file,
            line: line
        )
        let childElements = node.children.reduce(0) { $0 + $1.elements }
        XCTAssertEqual(
            node.elements,
            1 + childElements,
            "elements must be 1 + Σ attached children for \(node.name)",
            file: file,
            line: line
        )
        for child in node.children {
            assertRunningInvariants(child, file: file, line: line)
        }
    }

    // MARK: - Helpers

    private func ownSize(of node: ScanNode) -> Int64 {
        node.size - node.children.reduce(Int64(0)) { $0 + $1.size }
    }

    private func find(_ node: ScanNode, _ name: String) -> ScanNode? {
        if node.name == name { return node }
        for child in node.children {
            if let found = find(child, name) { return found }
        }
        return nil
    }
}
