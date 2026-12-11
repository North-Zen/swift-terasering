/// A bump allocator over one block of memory (specification section 3).
///
/// The arena owns its block. The block is released exactly once, when the arena's life ends. The type is
/// noncopyable, so there is one owner, a second release cannot be written, and the arena cannot be used
/// after `consume`.
///
/// There are two ways to use it.
///
/// **Safe mode.** `allocate(_:count:)` and `allocateBytes(size:align:)` return a span (`MutableSpan`) that borrows the arena.
/// The compiler rejects `reset()` while such a span is alive (it needs exclusive access to the arena), so a span
/// cannot be used after `reset` and cannot outlive the arena. Spans check their indices. Several spans can be
/// alive at the same time. The arena is not `Sendable`: the compiler rejects sharing it between concurrent
/// tasks, and it can still be moved to another task with `sending`.
///
/// **Unsafe mode.** `alloc(size:align:)` returns an offset in bytes from the start of the block (the form the
/// specification uses) and `unsafePointer(at:)` turns an offset into an address. Nothing checks them. An offset
/// used after `reset`, or outside the block, is the caller's error.
///
/// "Block" here is the allocation: 16 bytes of header (the cursor) and then `capacity` bytes of data. The
/// specification's block is the data part, and offsets are counted from its start.
///
/// `Arena` must not be made `Sendable`: `allocate` writes the cursor through a shared borrow, which is only safe
/// because no two tasks can hold the same arena. `scripts/compile-checks` has checks that fail if that changes.
///
/// Both modes use the same cursor, so they can be mixed. Memory is not zeroed and not initialized, and elements
/// are not destroyed: only trivial values belong in an arena.
@safe public struct Arena: ~Copyable {
    /// The block: 16 bytes of header (the cursor) followed by `capacity` bytes of data. The block start is
    /// aligned to 16, so the data start is too.
    @usableFromInline internal let base: UnsafeMutableRawPointer
    /// The number of bytes in the block, fixed at creation.
    public let capacity: Int

    /// The cursor lives in the block, so that allocation can go through a shared borrow of the arena. That is what
    /// lets several spans be alive at once while `reset` stays exclusive.
    @inlinable internal var cursor: UnsafeMutablePointer<Int> { unsafe base.assumingMemoryBound(to: Int.self) }
    @inlinable internal var data: UnsafeMutableRawPointer { unsafe base + 16 }

    /// The number of bytes consumed so far, padding included.
    @inlinable public var used: Int { unsafe cursor.pointee }

    /// Creates an arena with a block of `capacity` bytes, aligned to at least 16.
    /// - Throws: `invalidArgument` if `capacity` is not greater than 0, `outOfMemory` if the block
    ///   cannot be obtained.
    public init(capacity: Int) throws(ArenaError) {
        guard capacity > 0 else { throw .invalidArgument }
        let (total, overflow) = capacity.addingReportingOverflow(16)
        guard !overflow, let block = unsafe Block.allocate(byteCount: total, alignment: Block.minimumAlignment) else {
            throw .outOfMemory
        }
        unsafe block.storeBytes(of: 0, as: Int.self)
        unsafe self.base = unsafe block
        self.capacity = capacity
    }

    deinit {
        unsafe Block.release(base)
    }

    /// Reserves `size` bytes at an offset that is a multiple of `align`, and returns the offset.
    @inlinable internal func bump(size: Int, align: Int) throws(ArenaError) -> Int {
        guard size > 0 else { throw .invalidArgument }
        guard align > 0, align <= 16, align & (align - 1) == 0 else {
            throw .invalidArgument
        }
        let mask = align - 1
        let (padded, paddedOverflow) = unsafe cursor.pointee.addingReportingOverflow(mask)
        guard !paddedOverflow else { throw .full }
        let start = padded & ~mask
        let (end, endOverflow) = start.addingReportingOverflow(size)
        guard !endOverflow, end <= capacity else { throw .full }
        unsafe cursor.pointee = end
        return start
    }

    // MARK: Safe mode

    /// Reserves room for `count` values of `type` and returns a span over it. The memory is not initialized: each
    /// value is whatever bytes the block held, which is why `T` must be an `AnyBitPattern` type (no `Bool`, enum or
    /// pointer, whose bytes could be invalid).
    /// The span borrows the arena: `reset()` and the end of the arena's life cannot happen while it is alive.
    /// - Throws: `invalidArgument` if `count` is not greater than 0 or the alignment of `T` is above 16; `full` if the request does not fit or its size overflows. A failed call leaves `used` unchanged.
    @_lifetime(borrow self)
    @inlinable public func allocate<T: AnyBitPattern>(_ type: T.Type, count: Int) throws(ArenaError) -> MutableSpan<T> {
        guard count > 0 else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let start = try bump(size: size, align: MemoryLayout<T>.alignment)
        let pointer = unsafe (data + start).bindMemory(to: T.self, capacity: count)
        return unsafe _overrideLifetime(MutableSpan(_unsafeStart: pointer, count: count), borrowing: self)
    }

    /// Reserves `size` bytes at a multiple of `align` and returns a span of bytes over them. The memory is not
    /// initialized. The span borrows the arena, as for `allocate(_:count:)`.
    ///
    /// The result is a `MutableSpan<UInt8>` and not a `MutableRawSpan` on purpose: reading from a `MutableRawSpan`
    /// that came from a borrowed noncopyable value made the Swift 6.2.4 optimizer crash on Linux (see docs/STABILITY.md).
    /// - Throws: as `alloc(size:align:)`.
    @_lifetime(borrow self)
    @inlinable public func allocateBytes(size: Int, align: Int) throws(ArenaError) -> MutableSpan<UInt8> {
        let start = try bump(size: size, align: align)
        let pointer = unsafe (data + start).bindMemory(to: UInt8.self, capacity: size)
        return unsafe _overrideLifetime(MutableSpan(_unsafeStart: pointer, count: size), borrowing: self)
    }

    // MARK: Unsafe mode

    /// Reserves `size` bytes whose offset is a multiple of `align` and returns that offset (specification
    /// section 3.2). The offset is not tied to the arena by the compiler.
    /// - Throws: `invalidArgument` if `size` is not greater than 0 (checked first) or `align` is not a
    ///   power of two in 1...16, `full` if the request does not fit. A failed call leaves `used` unchanged.
    @inlinable public mutating func alloc(size: Int, align: Int) throws(ArenaError) -> Int {
        try bump(size: size, align: align)
    }

    /// Sets `used` to 0. Every offset returned by `alloc` before is invalid afterwards. The block is kept and its
    /// contents are unspecified. Needs exclusive access, so it cannot run while a span is alive.
    @inlinable public mutating func reset() {
        unsafe cursor.pointee = 0
    }

    /// The address of the byte at `offset`, for an offset returned by `alloc` since the last `reset`.
    /// Unsafe: the offset is not checked beyond a debug assertion, and the address is valid only while the arena
    /// is alive and not reset.
    @unsafe @inlinable public func unsafePointer(at offset: Int) -> UnsafeMutableRawPointer {
        assert(offset >= 0 && offset < capacity, "offset outside the block")
        return unsafe data + offset
    }
}
