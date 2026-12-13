/// A bump allocator over one block of memory (specification section 3).
///
/// The arena owns its block. The block is released exactly once, when the arena's life ends. (An arena created with
/// `init(region:)` works over memory the caller provides instead, and releases nothing.) The type is
/// noncopyable, so there is one owner, a second release cannot be written, and the arena cannot be used
/// after `consume`.
///
/// There are two ways to use it.
///
/// **Safe mode.** `allocate(_:count:)` and `allocateBytes(byteCount:alignment:)` return an `ArenaSpan` that borrows the
/// arena. A span cannot be used after `reset` and cannot outlive the arena: for an arena in a local variable the
/// compiler rejects `reset()` while a span is alive; for an arena stored in an actor or a global, where another call
/// can run during an `await`, `reset()` and the end of the arena's life trap while a span is alive. See `ArenaSpan`
/// for the one case that neither covers. Spans check their indices. Several spans can be alive at the same time. The arena is not
/// `Sendable`: the compiler rejects sharing it between concurrent tasks, and it can still be moved to another task
/// with `sending`.
///
/// **Unsafe mode.** `allocateOffset(byteCount:alignment:)` returns an offset in bytes from the start of the block (the form the
/// specification uses) and `unsafePointer(at:)` turns an offset into an address. Nothing checks them. An offset
/// used after `reset`, or outside the block, is the caller's error.
///
/// "Block" here is the allocation: 16 bytes of header (the cursor, then the number of live spans) and then `capacity` bytes of data. The
/// specification's block is the data part, and offsets are counted from its start.
///
/// `Arena` is explicitly not `Sendable` (the conformance is declared unavailable): `allocate` writes the cursor
/// through a shared borrow, which is only safe because no two tasks can hold the same arena. A client that writes
/// `extension Arena: @unchecked @retroactive Sendable {}` overrides this with only a warning (Measured, Swift 6.2.3);
/// do not do that.
///
/// Both modes use the same cursor, so they can be mixed. Memory is not zeroed and not initialized, except by
/// `allocate(repeating:count:)` and `allocateZeroed(_:count:)`, which pay for the writes; elements are never destroyed:
/// only trivial values belong in an arena.
@available(swift, introduced: 6.0, message: "Terasering needs Swift 6 language mode: in Swift 5 mode the compiler does not stop two threads from sharing an arena or a pool (docs/SAFETY.md)")
@safe public struct Arena: ~Copyable {
    /// The block: 16 bytes of header (the cursor, then the number of live spans) followed by `capacity` bytes of data. The block start is
    /// aligned to 16, so the data start is too.
    @usableFromInline internal let base: UnsafeMutableRawPointer
    /// The number of data bytes, fixed at creation (the 16 bytes of header are not counted).
    public let capacity: Int
    /// True when the arena obtained its block (`init(capacity:)`) and releases it when its life ends; false for an
    /// arena over memory the caller provides (`init(region:)`), which releases nothing.
    internal let ownsBlock: Bool

    /// The cursor lives in the block, so that allocation can go through a shared borrow of the arena. That is what
    /// lets several spans be alive at once while `reset` stays exclusive.
    @inlinable internal var cursor: UnsafeMutablePointer<Int> { unsafe base.assumingMemoryBound(to: Int.self) }
    /// The number of `ArenaSpan`s alive. It lives in the block, next to the cursor, so that it stays right when the
    /// arena is moved or swapped: a span counts against the block it points into.
    @inlinable internal var liveSpans: UnsafeMutablePointer<Int> { unsafe (base + 8).assumingMemoryBound(to: Int.self) }
    @inlinable internal var data: UnsafeMutableRawPointer { unsafe base + 16 }

    /// The number of `ArenaSpan`s from this arena that are alive. `reset()` and the end of the arena's life trap while
    /// it is not 0; an actor can check it first and wait or refuse instead.
    @inlinable public var liveSpanCount: Int { unsafe liveSpans.pointee }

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
        // The header is 16 bytes, all zeroed: the cursor at byte 0 and the live-span count at byte 8. They are
        // bound as Ints, as many as fit in 16 bytes, so that the count is set to 0 also where `Int` is 4 bytes.
        unsafe block.initializeMemory(as: Int.self, repeating: 0, count: 16 / MemoryLayout<Int>.stride)
        unsafe self.base = unsafe block
        self.capacity = capacity
        self.ownsBlock = true
    }

    /// Creates an arena over memory the caller provides, so that the library obtains no memory at all (for a target
    /// without a heap, or memory placed by the caller). The region's start is rounded up to a multiple of 16, the
    /// first 16 bytes from there hold the header, and every byte after them is data: `capacity` is
    /// `region.count` minus the padding and the header. The arena works as one from `init(capacity:)`.
    ///
    /// Unsafe: the region must stay valid until the arena's life ends, and must not be read, written or used for
    /// another arena or pool in that time. The arena never releases the region; what happens to it after the arena's
    /// life ends is the caller's business.
    /// - Throws: `invalidArgument` if the region has no address, or leaves no data byte after the alignment padding
    ///   and the header.
    @unsafe public init(region: UnsafeMutableRawBufferPointer) throws(ArenaError) {
        guard let start = region.baseAddress else { throw .invalidArgument }
        let padding = unsafe Block.padding(toAlign: start, to: Block.minimumAlignment)
        // padding is at most 15, so padding + 16 cannot overflow; count - (padding + 16) cannot either (count >= 0).
        let usable = region.count - (padding + 16)
        guard usable > 0 else { throw .invalidArgument }
        let block = unsafe start + padding
        unsafe block.initializeMemory(as: Int.self, repeating: 0, count: 16 / MemoryLayout<Int>.stride)
        unsafe self.base = unsafe block
        self.capacity = usable
        self.ownsBlock = false
    }

    deinit {
        if unsafe liveSpans.pointee != 0 { teraseringTrap("Arena ended while an ArenaSpan from it is alive") }
        if ownsBlock { unsafe Block.release(base) }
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
    /// value is whatever bytes the block held, which is why `T` must be a `FullyInhabited` type (no `Bool`, enum or
    /// pointer, whose bytes could be invalid).
    /// The span borrows the arena: `reset()` and the end of the arena's life cannot happen while it is alive (refused
    /// by the compiler where it can see it, a trap otherwise).
    /// - Throws: `invalidArgument` if `count` is not greater than 0, the alignment of `T` is above 16 (the current
    ///   limit), or the compiler's size of `T` is known to be wrong (`FullyInhabited.hasValidLayout`); `full` if the
    ///   request does not fit or its size overflows. A failed call leaves `used` unchanged.
    @_lifetime(borrow self)
    @inlinable public func allocate<T: FullyInhabited>(_ type: T.Type, count: Int) throws(ArenaError) -> ArenaSpan<T> {
        guard count > 0, T.hasValidLayout else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let start = try bump(size: size, align: MemoryLayout<T>.alignment)
        let pointer = unsafe (data + start).bindMemory(to: T.self, capacity: count)
        return unsafe ArenaSpan(self, start: pointer, count: count)
    }

    /// Reserves room for `count` values of `T`, sets every one of them to `value`, and returns a span over them (an
    /// `ArenaValues<T>`, which is `ArenaSpan<T>` when `T` is also `FullyInhabited`). The
    /// memory is initialized, so `T` may have invalid bit patterns (`Bool`, an enum, an optional): it must conform to
    /// `ArenaElement`, which is about a size the arena can trust, not about bit patterns. The writes cost time in
    /// proportion to `count`, paid only by callers of this method. The span borrows the arena, as for
    /// `allocate(_:count:)`.
    /// - Throws: `invalidArgument` if `count` is not greater than 0, the alignment of `T` is above 16 (the current
    ///   limit), or the compiler's size of `T` is known to be wrong (`ArenaElement.hasValidArenaLayout`); `full` if the
    ///   request does not fit or its size overflows. A failed call leaves `used` unchanged and writes nothing.
    @_lifetime(borrow self)
    @inlinable public func allocate<T: ArenaElement>(repeating value: T, count: Int) throws(ArenaError) -> ArenaValues<T> {
        guard count > 0, T.hasValidArenaLayout else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let start = try bump(size: size, align: MemoryLayout<T>.alignment)
        let pointer = unsafe (data + start).bindMemory(to: T.self, capacity: count)
        unsafe pointer.initialize(repeating: value, count: count)
        return unsafe ArenaValues(self, start: pointer, count: count)
    }

    /// Reserves room for `count` values of `type`, sets all their bytes to zero, and returns a span over them. Every
    /// value is the one whose bits are all zero (0 for the integer and floating point types), which is a valid value
    /// only because `T` is `FullyInhabited`; for a type such as a non-optional pointer, zero bits are not a valid value,
    /// so there is no zeroed variant for `ArenaElement`. The writes cost time in proportion to the size. The span
    /// borrows the arena, as for `allocate(_:count:)`.
    /// - Throws: as `allocate(_:count:)`. A failed call leaves `used` unchanged and writes nothing.
    @_lifetime(borrow self)
    @inlinable public func allocateZeroed<T: FullyInhabited>(_ type: T.Type, count: Int) throws(ArenaError) -> ArenaSpan<T> {
        guard count > 0, T.hasValidLayout else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let start = try bump(size: size, align: MemoryLayout<T>.alignment)
        unsafe (data + start).initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let pointer = unsafe (data + start).bindMemory(to: T.self, capacity: count)
        return unsafe ArenaSpan(self, start: pointer, count: count)
    }

    /// Reserves `size` bytes at a multiple of `align` and returns a span of bytes over them. The memory is not
    /// initialized. The span borrows the arena, as for `allocate(_:count:)`.
    ///
    /// The result holds `UInt8` values and not raw bytes on purpose: reading from a `MutableRawSpan` that came from a
    /// borrowed noncopyable value made the Swift 6.2.4 optimizer crash on Linux (see docs/STABILITY.md).
    /// - Throws: as `allocateOffset(byteCount:alignment:)`.
    @_lifetime(borrow self)
    @inlinable public func allocateBytes(byteCount: Int, alignment: Int) throws(ArenaError) -> ArenaSpan<UInt8> {
        let start = try bump(size: byteCount, align: alignment)
        let pointer = unsafe (data + start).bindMemory(to: UInt8.self, capacity: byteCount)
        return unsafe ArenaSpan(self, start: pointer, count: byteCount)
    }

    // MARK: Unsafe mode

    /// Reserves `byteCount` bytes whose offset is a multiple of `alignment` and returns that offset (the
    /// specification's `alloc(size, align)`, section 3.2). The offset is not tied to the arena by the compiler.
    /// - Throws: `invalidArgument` if `byteCount` is not greater than 0 (checked first) or `alignment` is not a
    ///   power of two in 1...16, `full` if the request does not fit. A failed call leaves `used` unchanged.
    @inlinable public mutating func allocateOffset(byteCount: Int, alignment: Int) throws(ArenaError) -> Int {
        try bump(size: byteCount, align: alignment)
    }

    /// Sets `used` to 0. Every offset returned by `allocateOffset` before is invalid afterwards. The block is kept and its
    /// contents are unspecified. Traps if an `ArenaSpan` from this arena is alive (where the compiler can see that,
    /// for an arena in a local variable or a parameter, it rejects the call instead).
    @inlinable public mutating func reset() {
        if unsafe liveSpans.pointee != 0 { teraseringTrap("Arena.reset() while an ArenaSpan from it is alive") }
        unsafe cursor.pointee = 0
    }

    /// The address of the byte at `offset`, for an offset returned by `allocateOffset` since the last `reset`.
    /// Unsafe: the offset is not checked beyond a debug assertion, and the address is valid only while the arena
    /// is alive and not reset.
    @unsafe @inlinable public func unsafePointer(at offset: Int) -> UnsafeMutableRawPointer {
        assert(offset >= 0 && offset < capacity, "offset outside the block")
        return unsafe data + offset
    }
}

/// `Arena` must never be shared between tasks: `allocate` changes the cursor through a shared borrow.
@available(*, unavailable)
extension Arena: Sendable {}
