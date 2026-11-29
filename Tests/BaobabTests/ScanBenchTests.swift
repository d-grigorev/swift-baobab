import XCTest
@testable import Baobab

/// Skipped by default; run with `BAOBAB_BENCH=1 swift test --filter ScanBench`.
final class ScanBenchTests: XCTestCase {
    func testBenchScanHomeLibrary() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["BAOBAB_BENCH"] != nil,
            "set BAOBAB_BENCH=1 to run the scan benchmark"
        )

        let path = ProcessInfo.processInfo.environment["BAOBAB_BENCH_PATH"]
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library")
        let dir = URL(fileURLWithPath: path)
        let options = DirectoryScanner.Options(
            preferBulk: ProcessInfo.processInfo.environment["BAOBAB_BULK"] != "0"
        )
        let start = Date()
        let scanner = DirectoryScanner(rootURL: dir, options: options)
        let outcome = try await scanner.run()
        var drainResult = scanner.drain()
        drainResult.apply()
        print(String(format: "BENCH backend: bulk=%@", options.preferBulk ? "yes" : "no"))
        let elapsed = Date().timeIntervalSince(start)

        let enumerateSeconds = Double(outcome.enumerateNanos) / 1_000_000_000
        print(String(
            format: "BENCH scan: %.2f s (enumerate %.2f s, other %.2f s) | size %lld | elements %d | depth %d",
            elapsed,
            enumerateSeconds,
            max(elapsed - enumerateSeconds, 0),
            outcome.root.size,
            outcome.root.elements,
            outcome.maxDepth
        ))
    }
}
