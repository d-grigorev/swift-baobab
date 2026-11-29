import XCTest
@testable import Baobab

/// The deadline guard: a blocked directory open must degrade the scan, never
/// hang it. (Reproduced in the wild by `open()` on app-container paths while
/// containermanagerd is wedged — even Apple's `du` blocks there.)
final class GuardedEnumerationTests: XCTestCase {
    private func scanner() -> DirectoryScanner {
        DirectoryScanner(rootURL: URL(fileURLWithPath: "/tmp"))
    }

    func testFastResultPassesThrough() {
        let result = scanner().guarded(timeout: 2) { "value" }
        XCTAssertEqual(result.value, "value")
        XCTAssertFalse(result.timedOut)
        XCTAssertFalse(result.exceeded)
    }

    func testSlowOperationTimesOutInsteadOfHanging() {
        let start = Date()
        let result = scanner().guarded(timeout: 0.2) { () -> String? in
            Thread.sleep(forTimeInterval: 5)
            return "late"
        }

        XCTAssertNil(result.value)
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.exceeded)
        XCTAssertLessThan(
            Date().timeIntervalSince(start),
            2,
            "the caller must be released as soon as the deadline passes"
        )
    }

    func testTooManyTimeoutsFlagTheScanAsStalled() {
        let target = scanner()
        var exceededOnLast = false

        for _ in 0..<16 {
            let result = target.guarded(timeout: 0.1) { () -> String? in
                Thread.sleep(forTimeInterval: 0.4)
                return nil
            }
            XCTAssertTrue(result.timedOut)
            exceededOnLast = result.exceeded
        }

        XCTAssertTrue(
            exceededOnLast,
            "after \(16) abandoned reads the scan should abort instead of grinding on"
        )
    }
}
