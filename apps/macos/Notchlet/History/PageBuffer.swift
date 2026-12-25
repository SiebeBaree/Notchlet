import Foundation

/// A file on its way through memory, in 256 KiB reads that use the same pages
/// again. Logs are hundreds of megabytes, and neither usual way gives that
/// memory back: `FileHandle.read` hands out autoreleased `Data` that piles up
/// until the read is over, and `malloc` keeps freed blocks of this size for
/// itself. Pages straight from the kernel are gone with the buffer.
nonisolated struct PageBuffer {
    static let chunkSize = 256 * 1024

    private var pages = Self.map(chunkSize)
    /// Bytes in use, from the start of `pages`.
    private(set) var count = 0

    /// Shares the pages. Keeping one keeps all of them, and moves the buffer to
    /// memory from `malloc` when it changes, so copy what outlives the read.
    subscript(range: Range<Int>) -> Data { pages[range] }

    /// Appends the next chunk of the file and returns its size, 0 at the end.
    mutating func read(from handle: FileHandle, at offset: UInt64, limit: UInt64 = .max) throws -> Int {
        if count == pages.count {
            let full = pages
            pages = Self.map(count * 2)
            pages.withUnsafeMutableBytes { _ = full.copyBytes(to: $0) }
        }
        let size = Int(min(limit, UInt64(min(Self.chunkSize, pages.count - count))))
        let read = pages.withUnsafeMutableBytes { bytes in
            pread(handle.fileDescriptor, bytes.baseAddress! + count, size, off_t(offset))
        }
        guard read >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        count += read
        return read
    }

    /// `memchr` rather than `firstIndex(of:)`: this runs over every byte of
    /// every log, and the generic search is many times slower.
    func indexOfNewline(from start: Int) -> Int? {
        pages.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress,
                  let found = memchr(base + start, Int32(UInt8(ascii: "\n")), count - start)
            else { return nil }
            return UnsafeRawPointer(found) - base
        }
    }

    mutating func removeFirst(_ size: Int) {
        guard size > 0 else { return }
        count -= size
        pages.withUnsafeMutableBytes { bytes in
            _ = memmove(bytes.baseAddress!, bytes.baseAddress! + size, count)
        }
    }

    mutating func removeAll(after end: Int) {
        count = end
    }

    private static func map(_ size: Int) -> Data {
        let pages = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let pages, pages != MAP_FAILED else { return Data(count: size) }
        return Data(bytesNoCopy: pages, count: size, deallocator: .unmap)
    }
}
