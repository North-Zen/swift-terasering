/// A bump allocator that grows: when a request does not fit in its current block, it obtains another block and chains
/// it to the ones it holds. This type is outside the specification (SPEC.md section 6 allows typed layers on top of
/// it); the specification's `Arena` keeps a capacity fixed at creation, and this type does not change that.
///
/// **Blocks never move.** A new block is added next to the others, so every span handed out earlier stays where it
/// is and stays valid until `reset()` or the end of the arena's life. A request that does not fit leaves the rest of
/// the current block unused.
///
/// **Size of a new block.** The first block holds `blockCapacity` bytes. Each new block holds twice the bytes of the
/// one before it, up to `maximumBlockCapacity` (no cap when it is `nil`), and at least the bytes of the request that
/// made it, so a request larger than that size gets a block of its own. Pass `maximumBlockCapacity: blockCapacity` for
/// blocks of one size. With `maximumCapacity`, the blocks together never hold more than that many bytes: a request
/// that would need more throws `full`, and the last block is made smaller to stay within the limit. A block that the
/// system refuses throws `outOfMemory`. A failed call leaves the arena as it was.
///
/// **Reset.** `reset()` keeps every block and starts again from the first one: a program that repeats the same work
/// after each reset obtains no new block once the arena has grown to fit it. `reset(keepingCapacity: false)`
/// releases every block but the first.
///
/// **Safe mode only.** `allocate(_:count:)`, `allocate(repeating:count:)`, `allocateZeroed(_:count:)` and
/// `allocateBytes(byteCount:alignment:)` work as on `Arena`, with the same element type rules, and return the same
/// `ArenaSpan` / `ArenaValues` types, borrowed from this arena. There is no unsafe offset mode: an offset counts from
/// the start of one block, and the arena holds many.
///
/// The spans are counted, as for `Arena`: the compiler rejects `reset()` while a span from an arena in a local
/// variable is alive, and `reset()` and the end of the arena's life trap while a span is alive where the compiler
/// cannot see it (an arena stored in an actor or a global). The checks stay in a build with `-Ounchecked`.
///
/// The type is noncopyable and not `Sendable`, like `Arena`. No lock is taken. Memory is not initialized except by
/// `allocate(repeating:count:)` and `allocateZeroed(_:count:)`, and elements are never destroyed.
///
/// Layout: a header of 12 `Int` words, obtained apart from the blocks, holds the state that allocation changes through
/// a shared borrow (the cursor, the end of the current block, the live-span count, the bookkeeping of the chain) and
/// the settings. Each block starts with 16 bytes (the address of the next block, then the block's data capacity)
/// followed by its data, aligned to 16.
@available(swift, introduced: 6.0, message: "Terasering needs Swift 6 language mode: in Swift 5 mode the compiler does not stop two threads from sharing an arena or a pool (docs/SAFETY.md)")
@safe public struct ChainedArena: ~Copyable {
    /// The header: `Int` words at the indices below. It is the only stored property, on purpose: a struct of one
    /// pointer is passed in a register, and the optimizer then sees that every span and every allocation in a loop use
    /// the same header. With the settings stored next to it (a struct of 41 bytes), each borrow copied the struct and
    /// the fast path ran about 10 times slower (Measured, Apple M1, Swift 6.4.3, Bench `scratch-terasering-chained`).
    @usableFromInline internal let header: UnsafeMutablePointer<Int>

    /// The data capacity of the first block, which the arena keeps until its life ends.
    public var blockCapacity: Int { unsafe header[Self.blockCapacityWord] }
    /// The largest data capacity of a block made by doubling, or `nil` for no cap. A single request larger than that
    /// still gets a block of its own size.
    public var maximumBlockCapacity: Int? { unsafe Self.optional(header[Self.maximumBlockCapacityWord]) }
    /// The most data bytes all blocks together may hold, or `nil` for no limit.
    public var maximumCapacity: Int? { unsafe Self.optional(header[Self.maximumCapacityWord]) }

    /// A setting stored as 0 for `nil` (a set value is always greater than 0).
    internal static func optional(_ word: Int) -> Int? { word == 0 ? nil : word }

    // Header word indices.
    @inlinable static var cursorWord: Int { 0 }        // address of the next free byte in the current block
    @inlinable static var endWord: Int { 1 }           // address one past the current block's data
    @inlinable static var liveWord: Int { 2 }          // number of live spans
    @inlinable static var currentWord: Int { 3 }       // address of the current block
    @inlinable static var firstWord: Int { 4 }         // address of the first block
    @inlinable static var usedBeforeWord: Int { 5 }    // bytes used in the blocks left before the current one
    @inlinable static var capacityWord: Int { 6 }      // data bytes of all blocks held
    @inlinable static var blockCountWord: Int { 7 }    // number of blocks held
    @inlinable static var nextSizeWord: Int { 8 }      // data capacity of the next block made by doubling
    @inlinable static var blockCapacityWord: Int { 9 } // the settings given at creation, 0 for nil
    @inlinable static var maximumBlockCapacityWord: Int { 10 }
    @inlinable static var maximumCapacityWord: Int { 11 }
    @inlinable static var headerWords: Int { 12 }

    /// Bytes before the data in each block: the next block's address and the data capacity.
    @inlinable static var blockHeaderBytes: Int { 16 }

    @inlinable internal var liveSpans: UnsafeMutablePointer<Int> { unsafe header + Self.liveWord }

    /// The number of `ArenaSpan`s from this arena that are alive. `reset()` and the end of the arena's life trap while
    /// it is not 0.
    @inlinable public var liveSpanCount: Int { unsafe header[Self.liveWord] }

    /// The bytes consumed since creation or the last `reset()`, padding included. The unused end of a block that a
    /// request did not fit in is not counted.
    @inlinable public var used: Int {
        let current = unsafe header[Self.currentWord]
        return unsafe header[Self.usedBeforeWord] &+ (header[Self.cursorWord] &- (current &+ Self.blockHeaderBytes))
    }

    /// The data bytes of all the blocks the arena holds now.
    @inlinable public var capacity: Int { unsafe header[Self.capacityWord] }

    /// The number of blocks the arena holds now, 1 or more.
    @inlinable public var blockCount: Int { unsafe header[Self.blockCountWord] }

    /// Creates an arena whose first block holds `blockCapacity` bytes, aligned to at least 16.
    /// - Parameters:
    ///   - blockCapacity: the data capacity of the first block, greater than 0.
    ///   - maximumBlockCapacity: the cap on the doubling of block sizes, at least `blockCapacity`, or `nil` for none.
    ///   - maximumCapacity: the most data bytes all blocks together may hold, at least `blockCapacity`, or `nil` for
    ///     no limit.
    /// - Throws: `invalidArgument` if an argument is outside its range, `outOfMemory` if a block cannot be obtained.
    public init(blockCapacity: Int, maximumBlockCapacity: Int? = nil, maximumCapacity: Int? = nil) throws(ArenaError) {
        guard blockCapacity > 0 else { throw .invalidArgument }
        if let maximumBlockCapacity, maximumBlockCapacity < blockCapacity { throw .invalidArgument }
        if let maximumCapacity, maximumCapacity < blockCapacity { throw .invalidArgument }
        guard let raw = unsafe Block.allocate(
            byteCount: Self.headerWords * MemoryLayout<Int>.stride, alignment: Block.minimumAlignment
        ) else { throw .outOfMemory }
        let header = unsafe raw.bindMemory(to: Int.self, capacity: Self.headerWords)
        guard let first = unsafe Self.makeBlock(capacity: blockCapacity) else {
            unsafe Block.release(raw)
            throw .outOfMemory
        }
        unsafe header.initialize(repeating: 0, count: Self.headerWords)
        unsafe self.header = header
        unsafe header[Self.blockCapacityWord] = blockCapacity
        unsafe header[Self.maximumBlockCapacityWord] = maximumBlockCapacity ?? 0
        unsafe header[Self.maximumCapacityWord] = maximumCapacity ?? 0
        let address = Int(bitPattern: first)
        unsafe header[Self.firstWord] = address
        unsafe header[Self.capacityWord] = blockCapacity
        unsafe header[Self.blockCountWord] = 1
        unsafe header[Self.nextSizeWord] = Self.grown(blockCapacity, cap: maximumBlockCapacity)
        unsafe Self.enter(header, block: address)
    }

    deinit {
        if unsafe header[Self.liveWord] != 0 { teraseringTrap("ChainedArena ended while an ArenaSpan from it is alive") }
        var block = unsafe header[Self.firstWord]
        while block != 0 {
            let next = Self.nextBlock(of: block)
            unsafe Block.release(UnsafeMutableRawPointer(bitPattern: block).unsafelyUnwrapped)
            block = next
        }
        unsafe Block.release(UnsafeMutableRawPointer(header))
    }

    // MARK: Blocks

    /// A new block of `capacity` data bytes with no next block, or nil if the system refuses it.
    internal static func makeBlock(capacity: Int) -> UnsafeMutableRawPointer? {
        let (total, overflow) = capacity.addingReportingOverflow(blockHeaderBytes)
        guard !overflow, let block = unsafe Block.allocate(byteCount: total, alignment: Block.minimumAlignment) else {
            return nil
        }
        // All 16 header bytes are bound as Ints and set: 0, then the capacity. Where `Int` is 4 bytes the two words
        // take 8 bytes and the other 8 are zeroed too, so no byte of the header is left uninitialized.
        let words = unsafe block.initializeMemory(
            as: Int.self, repeating: 0, count: blockHeaderBytes / MemoryLayout<Int>.stride)
        unsafe words[1] = capacity
        return unsafe block
    }

    @inlinable internal static func nextBlock(of block: Int) -> Int {
        unsafe UnsafeMutablePointer<Int>(bitPattern: block).unsafelyUnwrapped[0]
    }

    @inlinable internal static func blockDataCapacity(of block: Int) -> Int {
        unsafe UnsafeMutablePointer<Int>(bitPattern: block).unsafelyUnwrapped[1]
    }

    /// Makes `block` the current block, with nothing used in it.
    @inlinable internal static func enter(_ header: UnsafeMutablePointer<Int>, block: Int) {
        let data = block &+ blockHeaderBytes
        unsafe header[currentWord] = block
        unsafe header[cursorWord] = data
        unsafe header[endWord] = data &+ blockDataCapacity(of: block)
    }

    /// Twice `size`, at most `cap` (and at most `Int.max`).
    @usableFromInline internal static func grown(_ size: Int, cap: Int?) -> Int {
        let (doubled, overflow) = size.multipliedReportingOverflow(by: 2)
        let next = overflow ? Int.max : doubled
        if let cap { return min(next, cap) }
        return next
    }

    // MARK: Allocation

    /// Reserves `size` bytes at an address that is a multiple of `align`, in the current block if they fit there
    /// (a plain bump), otherwise in another block (`chain`).
    @inlinable internal func bump(size: Int, align: Int) throws(ArenaError) -> UnsafeMutableRawPointer {
        guard size > 0 else { throw .invalidArgument }
        guard align > 0, align <= 16, align & (align - 1) == 0 else { throw .invalidArgument }
        let mask = UInt(bitPattern: align &- 1)
        let cursor = UInt(bitPattern: unsafe header[Self.cursorWord])
        let end = UInt(bitPattern: unsafe header[Self.endWord])
        // cursor <= end always holds, so no subtraction below can wrap, whatever the addresses are.
        let room = end &- cursor
        let padding = (0 &- cursor) & mask
        if padding <= room, UInt(bitPattern: size) <= room &- padding {
            let start = cursor &+ padding
            unsafe header[Self.cursorWord] = Int(bitPattern: start &+ UInt(bitPattern: size))
            return unsafe UnsafeMutableRawPointer(bitPattern: start).unsafelyUnwrapped
        }
        return try unsafe chain(size: size)
    }

    /// The request does not fit in the current block. Uses the first later block it fits in (blocks kept by
    /// `reset()`), or obtains a new block and puts it at the end of the chain. Every block's data starts at an address
    /// aligned to 16, so a request fits in a block when its size does. Changes nothing when it throws.
    @usableFromInline @inline(never)
    internal func chain(size: Int) throws(ArenaError) -> UnsafeMutableRawPointer {
        let current = unsafe header[Self.currentWord]
        var last = current
        var next = Self.nextBlock(of: current)
        while next != 0 {
            if size <= Self.blockDataCapacity(of: next) { return unsafe move(to: next, size: size) }
            last = next
            next = Self.nextBlock(of: next)
        }
        var newCapacity = max(unsafe header[Self.nextSizeWord], size)
        if let maximumCapacity {
            let remaining = unsafe maximumCapacity &- header[Self.capacityWord]
            guard size <= remaining else { throw .full }
            newCapacity = min(newCapacity, remaining)
        }
        guard let block = unsafe Self.makeBlock(capacity: newCapacity) else { throw .outOfMemory }
        let address = Int(bitPattern: block)
        unsafe UnsafeMutablePointer<Int>(bitPattern: last).unsafelyUnwrapped[0] = address
        unsafe header[Self.capacityWord] &+= newCapacity
        unsafe header[Self.blockCountWord] &+= 1
        unsafe header[Self.nextSizeWord] = Self.grown(header[Self.nextSizeWord], cap: maximumBlockCapacity)
        return unsafe move(to: address, size: size)
    }

    /// Leaves the current block for `block` and reserves `size` bytes at its start.
    internal func move(to block: Int, size: Int) -> UnsafeMutableRawPointer {
        let current = unsafe header[Self.currentWord]
        unsafe header[Self.usedBeforeWord] &+= header[Self.cursorWord] &- (current &+ Self.blockHeaderBytes)
        unsafe Self.enter(header, block: block)
        let start = unsafe header[Self.cursorWord]
        unsafe header[Self.cursorWord] = start &+ size
        return unsafe UnsafeMutableRawPointer(bitPattern: start).unsafelyUnwrapped
    }

    // MARK: Safe mode

    /// Reserves room for `count` values of `type` and returns a span over it, as `Arena.allocate(_:count:)`. The
    /// memory is not initialized, so `T` must be `FullyInhabited`. The span borrows the arena.
    /// - Throws: `invalidArgument` if `count` is not greater than 0, the alignment of `T` is above 16, or the
    ///   compiler's size of `T` is known to be wrong; `full` if the size overflows or a new block would pass
    ///   `maximumCapacity`; `outOfMemory` if the system refuses a new block. A failed call changes nothing.
    @_lifetime(borrow self)
    @inlinable public func allocate<T: FullyInhabited>(_ type: T.Type, count: Int) throws(ArenaError) -> ArenaSpan<T> {
        guard count > 0, T.hasValidLayout else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let raw = try unsafe bump(size: size, align: MemoryLayout<T>.alignment)
        let pointer = unsafe raw.bindMemory(to: T.self, capacity: count)
        return unsafe ArenaSpan(self, start: pointer, count: count)
    }

    /// Reserves room for `count` values of `T`, sets every one to `value`, and returns a span over them, as
    /// `Arena.allocate(repeating:count:)`. `T` must be an `ArenaElement`.
    /// - Throws: as `allocate(_:count:)`, with `ArenaElement.hasValidArenaLayout`. A failed call writes nothing.
    @_lifetime(borrow self)
    @inlinable public func allocate<T: ArenaElement>(repeating value: T, count: Int) throws(ArenaError) -> ArenaValues<T> {
        guard count > 0, T.hasValidArenaLayout else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let raw = try unsafe bump(size: size, align: MemoryLayout<T>.alignment)
        let pointer = unsafe raw.bindMemory(to: T.self, capacity: count)
        unsafe pointer.initialize(repeating: value, count: count)
        return unsafe ArenaValues(self, start: pointer, count: count)
    }

    /// Reserves room for `count` values of `type`, sets all their bytes to zero, and returns a span over them, as
    /// `Arena.allocateZeroed(_:count:)`.
    /// - Throws: as `allocate(_:count:)`. A failed call writes nothing.
    @_lifetime(borrow self)
    @inlinable public func allocateZeroed<T: FullyInhabited>(_ type: T.Type, count: Int) throws(ArenaError) -> ArenaSpan<T> {
        guard count > 0, T.hasValidLayout else { throw .invalidArgument }
        let (size, overflow) = MemoryLayout<T>.stride.multipliedReportingOverflow(by: count)
        guard !overflow else { throw .full }
        let raw = try unsafe bump(size: size, align: MemoryLayout<T>.alignment)
        unsafe raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let pointer = unsafe raw.bindMemory(to: T.self, capacity: count)
        return unsafe ArenaSpan(self, start: pointer, count: count)
    }

    /// Reserves `byteCount` bytes at a multiple of `alignment` and returns a span of bytes over them. The memory is
    /// not initialized.
    /// - Throws: `invalidArgument` if `byteCount` is not greater than 0 or `alignment` is not a power of two in
    ///   1...16; `full` or `outOfMemory` as `allocate(_:count:)`.
    @_lifetime(borrow self)
    @inlinable public func allocateBytes(byteCount: Int, alignment: Int) throws(ArenaError) -> ArenaSpan<UInt8> {
        let raw = try unsafe bump(size: byteCount, align: alignment)
        let pointer = unsafe raw.bindMemory(to: UInt8.self, capacity: byteCount)
        return unsafe ArenaSpan(self, start: pointer, count: byteCount)
    }

    // MARK: Reset

    /// Sets `used` to 0 and starts again from the first block. With `keepingCapacity` true (the default) every block
    /// is kept, and later requests use them again in order before a new block is obtained; with false, every block but
    /// the first is released and the doubling starts again from `blockCapacity`. The contents are unspecified.
    /// Traps if an `ArenaSpan` from this arena is alive (where the compiler can see that, it rejects the call instead).
    @inlinable public mutating func reset(keepingCapacity: Bool = true) {
        if unsafe header[Self.liveWord] != 0 { teraseringTrap("ChainedArena.reset() while an ArenaSpan from it is alive") }
        if !keepingCapacity { releaseLaterBlocks() }
        // As `enter`, with the first block's capacity read from the header instead of the block (two independent loads
        // instead of two dependent ones).
        let first = unsafe header[Self.firstWord]
        let data = first &+ Self.blockHeaderBytes
        unsafe header[Self.usedBeforeWord] = 0
        unsafe header[Self.currentWord] = first
        unsafe header[Self.cursorWord] = data
        unsafe header[Self.endWord] = data &+ header[Self.blockCapacityWord]
    }

    @usableFromInline @inline(never)
    internal func releaseLaterBlocks() {
        let first = unsafe header[Self.firstWord]
        var block = Self.nextBlock(of: first)
        while block != 0 {
            let next = Self.nextBlock(of: block)
            unsafe Block.release(UnsafeMutableRawPointer(bitPattern: block).unsafelyUnwrapped)
            block = next
        }
        unsafe UnsafeMutablePointer<Int>(bitPattern: first).unsafelyUnwrapped[0] = 0
        unsafe header[Self.capacityWord] = blockCapacity
        unsafe header[Self.blockCountWord] = 1
        unsafe header[Self.nextSizeWord] = Self.grown(blockCapacity, cap: maximumBlockCapacity)
    }
}

/// `ChainedArena` must never be shared between tasks: `allocate` changes the cursor through a shared borrow.
@available(*, unavailable)
extension ChainedArena: Sendable {}

extension ArenaValues {
    /// A span over memory of a `ChainedArena`, counted in its header.
    @_lifetime(borrow arena)
    @inlinable internal init(_ arena: borrowing ChainedArena, start: UnsafeMutablePointer<Element>, count: Int) {
        unsafe self.live = unsafe arena.liveSpans
        unsafe self.start = start
        self.count = count
        unsafe self.live.pointee &+= 1
    }
}
