/// A bump allocator over one block of memory (specification section 3).
///
/// The arena owns its block. The block is released exactly once, when the arena's life ends. The type is
/// noncopyable, so there is one owner, a second release cannot be written, and the arena cannot be used
/// after `consume`.
///
/// `alloc` returns an offset in bytes from the start of the block, and `pointer(at:)` turns an offset into
/// an address. Memory is not zeroed and not initialized. Elements are not destroyed: only trivial values
/// belong in an arena.
///
/// What this type does not provide: zeroing or initialization of memory, destruction of elements, protection
/// against use of an offset after `reset`, and thread safety.
public struct Arena: ~Copyable {
    @usableFromInline internal let base: UnsafeMutableRawPointer
    @usableFromInline internal var cursor: Int

    /// The number of bytes in the block, fixed at creation.
    public let capacity: Int

    /// The number of bytes consumed so far, padding included.
    @inlinable public var used: Int { cursor }

    /// Creates an arena with a block of `capacity` bytes, aligned to at least 16.
    /// - Throws: `invalidArgument` if `capacity` is not greater than 0, `outOfMemory` if the block
    ///   cannot be obtained.
    public init(capacity: Int) throws(ArenaError) {
        guard capacity > 0 else { throw .invalidArgument }
        guard let block = Block.allocate(byteCount: capacity, alignment: Block.minimumAlignment) else {
            throw .outOfMemory
        }
        self.base = block
        self.cursor = 0
        self.capacity = capacity
    }

    deinit {
        Block.release(base)
    }

    /// Reserves `size` bytes whose offset is a multiple of `align` and returns that offset.
    /// - Throws: `invalidArgument` if `size` is not greater than 0 (checked first) or `align` is not a
    ///   power of two in 1...16, `full` if the request does not fit. A failed call leaves `used` unchanged.
    @inlinable public mutating func alloc(size: Int, align: Int) throws(ArenaError) -> Int {
        guard size > 0 else { throw .invalidArgument }
        guard align > 0, align <= 16, align & (align - 1) == 0 else {
            throw .invalidArgument
        }
        let mask = align - 1
        let (padded, paddedOverflow) = cursor.addingReportingOverflow(mask)
        guard !paddedOverflow else { throw .full }
        let start = padded & ~mask
        let (end, endOverflow) = start.addingReportingOverflow(size)
        guard !endOverflow, end <= capacity else { throw .full }
        cursor = end
        return start
    }

    /// Sets `used` to 0. Every offset returned before is invalid afterwards. The block is kept and its
    /// contents are unspecified.
    @inlinable public mutating func reset() {
        cursor = 0
    }

    /// The address of the byte at `offset`, for an offset returned by `alloc` since the last `reset`.
    /// The offset is not checked beyond a debug assertion.
    @inlinable public func pointer(at offset: Int) -> UnsafeMutableRawPointer {
        assert(offset >= 0 && offset < capacity, "offset outside the block")
        return base + offset
    }
}
