import Darwin
import XCTest
@testable import Baobab

final class BulkStatTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("baobab-bulk-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    /// Validates the hand-rolled getattrlistbulk buffer parser against lstat
    /// ground truth (the layout is not declared anywhere Apple exposes — the
    /// header hides it behind __APPLE_API_UNSTABLE).
    func testEntriesMatchLstat() throws {
        try Data(count: 1_234_567).write(to: tempDir.appendingPathComponent("A.bin"))
        try FileManager.default.createDirectory(
            at: tempDir.appendingPathComponent("S"),
            withIntermediateDirectories: true
        )
        try Data(count: 5).write(to: tempDir.appendingPathComponent("S/inner.txt"))
        try FileManager.default.createSymbolicLink(
            at: tempDir.appendingPathComponent("link"),
            withDestinationURL: tempDir.appendingPathComponent("A.bin")
        )
        // Hard link: both names must report the same ATTR_CMN_FILEID (st_ino).
        try FileManager.default.linkItem(
            at: tempDir.appendingPathComponent("A.bin"),
            to: tempDir.appendingPathComponent("A-copy.bin")
        )

        var reader = BulkStat()
        let result = reader.readEntries(ofDirectoryAt: tempDir.path)

        guard case .success(let entries) = result else {
            XCTFail("bulk read failed: \(result)")
            return
        }
        XCTAssertEqual(entries.count, 4, "file, hard link, directory and symlink expected")

        let hardLinks = entries.filter { $0.name.hasSuffix(".bin") }
        XCTAssertEqual(hardLinks.count, 2)
        XCTAssertEqual(
            hardLinks.first?.inode,
            hardLinks.last?.inode,
            "both hard link names must share ATTR_CMN_FILEID"
        )

        for entry in entries {
            var info = stat()
            let path = tempDir.appendingPathComponent(entry.name).path
            XCTAssertEqual(lstat(path, &info), 0, "lstat \(entry.name)")

            let expectedType = info.st_mode & 0xF000
            switch entry.kind {
            case .directory:
                XCTAssertEqual(expectedType, 0x4000)
            case .regularFile:
                XCTAssertEqual(expectedType, 0x8000)
                XCTAssertEqual(entry.size, info.st_size, "size of \(entry.name)")
                XCTAssertEqual(entry.allocatedSize, info.st_blocks * 512, "alloc of \(entry.name)")
            case .symlink:
                XCTAssertEqual(expectedType, 0xA000)
            case .other:
                XCTFail("unexpected type for \(entry.name)")
            }

            XCTAssertEqual(entry.device, UInt32(bitPattern: info.st_dev), "dev of \(entry.name)")
            XCTAssertEqual(entry.inode, info.st_ino, "inode of \(entry.name)")

            let expectedMTime = Date(
                timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
                    + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
            )
            if let modified = entry.modified {
                XCTAssertEqual(
                    modified.timeIntervalSince1970,
                    expectedMTime.timeIntervalSince1970,
                    accuracy: 0.000_001,
                    "mtime of \(entry.name)"
                )
            } else {
                XCTFail("missing mtime for \(entry.name)")
            }
        }
    }

    func testReadsEmptyDirectory() throws {
        var reader = BulkStat()
        guard case .success(let entries) = reader.readEntries(ofDirectoryAt: tempDir.path) else {
            XCTFail("bulk read on empty directory failed")
            return
        }
        XCTAssertTrue(entries.isEmpty)
    }

    func testFailsGracefullyOnFile() throws {
        let file = tempDir.appendingPathComponent("plain.txt")
        try Data(count: 4).write(to: file)

        var reader = BulkStat()
        guard case .failure = reader.readEntries(ofDirectoryAt: file.path) else {
            XCTFail("expected failure when reading a non-directory")
            return
        }
    }
}
