import Darwin
import Foundation

/// One directory entry as returned by `getattrlistbulk(2)`.
struct BulkEntry {
    enum Kind {
        case directory
        case regularFile
        case symlink
        case other
    }

    let name: String
    let kind: Kind
    let device: UInt32
    let inode: UInt64
    /// Logical size (`st_size` equivalent).
    let size: Int64
    /// Allocated size (`st_blocks * 512` equivalent).
    let allocatedSize: Int64
    let modified: Date?
}

enum BulkError: Error {
    /// The filesystem/kernel does not support bulk queries: stop trying for the
    /// whole scan and use the Foundation fallback everywhere.
    case unsupported(errno: Int32)
    /// Per-directory failure (permissions, transient errors): fall back here.
    case failed(errno: Int32)
    /// Buffer contents did not parse: fall back for this directory.
    case malformed
}

/// `getattrlistbulk(2)`: fetches name + metadata for every entry of a
/// directory in (a few) bulk syscalls instead of one `lstat` per file.
///
/// Note: `sys/attr.h` hides `struct attrlist` and the `ATTR_*` constants behind
/// `__APPLE_API_UNSTABLE`, so the 24-byte layout and constants are defined
/// here (validated against a live buffer dump — see tests).
///
/// Wire format, per directory entry (each group starts 8-byte aligned):
/// `[u32 length][attribute_set_t returned][name: attrreference][devid: u32]
///  [objtype: u32][modtime: 2×u64][fileid: u64][datalen: u64][allocsize: u64]…`
/// — attributes appear in ascending bit order within each group, and
/// `returned` tells us which ones are actually present.
///
/// Note we ask for `ATTR_CMN_FILEID` (== `st_ino`, the man page) and *not*
/// the deprecated `ATTR_CMN_OBJID`, whose value differs per hard link.
struct BulkStat {
    private struct AttrList {
        var bitmapcount: UInt16 = 5 // ATTR_BIT_MAP_COUNT
        var reserved: UInt16 = 0
        var commonattr: UInt32
        var volattr: UInt32 = 0
        var dirattr: UInt32 = 0
        var fileattr: UInt32 = 0
        var forkattr: UInt32 = 0
    }

    private enum Const {
        static let cmnName: UInt32 = 0x00000001
        static let cmnDevid: UInt32 = 0x00000002
        static let cmnObjtype: UInt32 = 0x00000008
        static let cmnModtime: UInt32 = 0x00000400
        static let cmnFileid: UInt32 = 0x02000000
        static let cmnReturnedAttrs: UInt32 = 0x80000000
        static let fileDataLength: UInt32 = 0x00000200
        static let fileDataAllocSize: UInt32 = 0x00000400

        static let vreg: UInt32 = 1
        static let vdir: UInt32 = 2
        static let vlnk: UInt32 = 5
    }

    /// Reused across directories: one allocation for the whole scan.
    private var buffer: [UInt8] = []

    private static let initialBufferSize = 64 * 1024

    /// Set BAOBAB_TRACE_OPEN=1 to log every directory open to stderr (diagnosing
    /// directories whose open(2) blocks).
    private static let tracing = ProcessInfo.processInfo.environment["BAOBAB_TRACE_OPEN"] != nil

    mutating func readEntries(ofDirectoryAt path: String) -> Result<[BulkEntry], BulkError> {
        if buffer.count < Self.initialBufferSize {
            buffer = [UInt8](repeating: 0, count: Self.initialBufferSize)
        }
        if Self.tracing {
            FileHandle.standardError.write(Data("open: \(path)\n".utf8))
        }

        let fd = open(path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else {
            return .failure(.failed(errno: errno))
        }
        defer { close(fd) }

        var list = AttrList(
            commonattr: Const.cmnReturnedAttrs | Const.cmnName | Const.cmnObjtype |
                Const.cmnDevid | Const.cmnFileid | Const.cmnModtime,
            fileattr: Const.fileDataLength | Const.fileDataAllocSize
        )

        return buffer.withUnsafeMutableBytes { raw -> Result<[BulkEntry], BulkError> in
            guard let base = raw.baseAddress else { return .failure(.malformed) }
            var entries: [BulkEntry] = []

            while true {
                let ret: Int32 = withUnsafeMutablePointer(to: &list) { listPointer in
                    getattrlistbulk(
                        fd,
                        UnsafeMutableRawPointer(listPointer),
                        base,
                        raw.count,
                        0
                    )
                }

                if ret == 0 {
                    return .success(entries)
                }
                if ret < 0 {
                    let err = errno
                    if err == EINVAL || err == ENOTTY || err == ENOTSUP ||
                        err == EOPNOTSUPP || err == ENOSYS {
                        return .failure(.unsupported(errno: err))
                    }
                    return .failure(.failed(errno: err))
                }

                var offset = 0
                for _ in 0..<Int(ret) {
                    guard let parsed = Self.parseGroup(base: base, offset: offset, limit: raw.count) else {
                        return .failure(.malformed)
                    }
                    entries.append(parsed.entry)
                    offset = parsed.nextOffset
                }
            }
        }
    }

    private static func parseGroup(
        base: UnsafeMutableRawPointer,
        offset: Int,
        limit: Int
    ) -> (entry: BulkEntry, nextOffset: Int)? {
        guard offset + 24 <= limit else { return nil }

        let length = Int(base.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        guard length >= 24, offset + length <= limit else { return nil }

        let returnedCommon = base.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self)
        let returnedFile = base.loadUnaligned(fromByteOffset: offset + 16, as: UInt32.self)

        var cursor = offset + 24 // 4 (length) + 20 (attribute_set_t)
        var name: String?

        if returnedCommon & Const.cmnName != 0 {
            guard cursor + 8 <= offset + length else { return nil }
            let dataOffset = Int(base.loadUnaligned(fromByteOffset: cursor, as: Int32.self))
            let dataLength = Int(base.loadUnaligned(fromByteOffset: cursor + 4, as: UInt32.self))
            let stringStart = cursor + dataOffset
            guard dataOffset > 0, dataLength > 0,
                  stringStart >= offset, stringStart + dataLength <= offset + length
            else { return nil }
            // UTF-8, NUL terminated (per getattrlist(2)).
            name = String(cString: base.assumingMemoryBound(to: CChar.self).advanced(by: stringStart))
            cursor += 8
        }

        guard let entryName = name else { return nil }

        // Everything else we rely on must be present; if the filesystem skips
        // any of it, bail out so the caller falls back for this directory.
        let required = Const.cmnObjtype | Const.cmnDevid | Const.cmnFileid
        guard returnedCommon & required == required else { return nil }

        var device: UInt32 = 0
        var objType: UInt32 = 0
        var inode: UInt64 = 0
        var seconds: Int64 = 0
        var nanoseconds: Int64 = 0
        var hasModified = false
        var size: Int64 = 0
        var allocated: Int64 = 0

        if returnedCommon & Const.cmnDevid != 0 {
            guard cursor + 4 <= offset + length else { return nil }
            device = base.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
            cursor += 4
        }
        if returnedCommon & Const.cmnObjtype != 0 {
            guard cursor + 4 <= offset + length else { return nil }
            objType = base.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
            cursor += 4
        }
        if returnedCommon & Const.cmnModtime != 0 {
            guard let at = alignCursor(cursor, limit: offset + length) else { return nil }
            seconds = Int64(bitPattern: base.loadUnaligned(fromByteOffset: at, as: UInt64.self))
            nanoseconds = Int64(bitPattern: base.loadUnaligned(fromByteOffset: at + 8, as: UInt64.self))
            hasModified = true
            cursor = at + 16
        }
        if returnedCommon & Const.cmnFileid != 0 {
            guard let at = alignCursor(cursor, limit: offset + length) else { return nil }
            inode = base.loadUnaligned(fromByteOffset: at, as: UInt64.self)
            cursor = at + 8
        }
        if returnedFile & Const.fileDataLength != 0 {
            guard let at = alignCursor(cursor, limit: offset + length) else { return nil }
            size = Int64(bitPattern: base.loadUnaligned(fromByteOffset: at, as: UInt64.self))
            cursor = at + 8
        }
        if returnedFile & Const.fileDataAllocSize != 0 {
            guard let at = alignCursor(cursor, limit: offset + length) else { return nil }
            allocated = Int64(bitPattern: base.loadUnaligned(fromByteOffset: at, as: UInt64.self))
            cursor = at + 8
        }

        let kind: BulkEntry.Kind
        switch objType {
        case Const.vdir: kind = .directory
        case Const.vreg: kind = .regularFile
        case Const.vlnk: kind = .symlink
        default: kind = .other
        }

        // Regular files must carry their size.
        if kind == .regularFile, returnedFile & Const.fileDataLength == 0 {
            return nil
        }

        let modified: Date? = hasModified
            ? Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1_000_000_000)
            : nil

        let entry = BulkEntry(
            name: entryName,
            kind: kind,
            device: device,
            inode: inode,
            size: size,
            allocatedSize: allocated,
            modified: modified
        )
        return (entry, offset + length)
    }

    private static func alignCursor(_ value: Int, limit: Int) -> Int? {
        guard value <= limit else { return nil }
        let aligned = (value + 7) & ~7
        return aligned <= limit ? aligned : nil
    }
}

/// Identity of a file for hard-link de-duplication.
struct InodeKey: Hashable {
    let device: UInt32
    let inode: UInt64
}
