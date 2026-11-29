import XCTest
@testable import Baobab

/// The scan UX contract: while scanning the results page shows only the
/// spinner and counters — the tree and chart are built off-screen and appear
/// complete the moment the scan finishes.
@MainActor
final class ScanSessionTests: XCTestCase {
    private func makeFixture() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("session-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<20 {
            let sub = dir.appendingPathComponent("d\(i)")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data(count: 100).write(to: sub.appendingPathComponent("f.txt"))
        }
        return dir
    }

    func testTreeHiddenUntilScanFinishes() async throws {
        let dir = try makeFixture()
        defer { try? FileManager.default.removeItem(at: dir) }

        var failures: [String] = []
        let session = ScanSession(
            location: .folder(dir),
            options: .init(),
            onFailure: { failures.append($0) }
        )

        session.start()
        // Deterministic: start() clears the surface state synchronously and the
        // spawned tasks cannot run until this job yields.
        XCTAssertTrue(session.isScanning)
        XCTAssertNil(session.root, "tree must not surface during the scan")
        XCTAssertNil(session.displayRoot, "chart root must not surface during the scan")

        for _ in 0..<500 {
            if !session.isScanning { break }
            try await Task.sleep(for: .milliseconds(20))
            if session.isScanning {
                XCTAssertNil(session.root, "still hidden mid-scan")
                XCTAssertNil(session.displayRoot, "still hidden mid-scan")
            }
        }

        XCTAssertTrue(session.isFinished, "scan should complete, phase=\(session.phase)")
        XCTAssertTrue(failures.isEmpty, "no scan failure: \(failures)")

        // The complete tree appears at once — nothing trickles in afterwards.
        let root = try XCTUnwrap(session.root, "tree appears at completion")
        XCTAssertTrue(root === session.displayRoot, "chart roots the finished tree")
        XCTAssertTrue(root.isFinalized)
        XCTAssertEqual(root.children.count, 20, "every child present immediately")

        // Counters were the live progress all along.
        XCTAssertGreaterThan(session.scannedFiles, 0)
        XCTAssertGreaterThan(session.scannedDirectories, 0)
        XCTAssertEqual(
            session.scannedFiles + session.scannedDirectories,
            session.scannedElements
        )

        session.cancel()
    }
}
