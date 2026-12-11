/// A reference to one slot of a `Pool<Element>`: the slot index plus the slot's generation when it was issued.
///
/// The element type is part of the handle's type, so a handle from a `Pool<Int>` cannot be given to a `Pool<Float>`.
/// A handle from one pool given to another pool of the same element type is not detected: it is checked against
/// that pool's slots like any other handle (specification section 4.2).
///
/// The initializer is public so that a handle can be stored outside Swift (for example as two integers) and
/// rebuilt; a handle built from values that were never issued is reported as `invalidHandle` or `stale`.
public struct PoolHandle<Element: BitwiseCopyable>: Hashable, Sendable {
    public let index: UInt32
    public let generation: UInt32

    public init(index: UInt32, generation: UInt32) {
        self.index = index
        self.generation = generation
    }
}

/// A fixed-capacity pool of slots for one trivial element type, with generational handles
/// (specification section 4).
///
/// The pool owns one block that holds the elements, the per-slot generation and occupied flag, and the free
/// list. Creation is the only operation that allocates, and the block is released exactly once, when the
/// pool's life ends. The type is noncopyable, so there is one owner and no use after `consume`.
///
/// Free slots are reused in last in, first out order (specification section 4.4). All operations are O(1) except
/// `init` and `reset`, which are O(capacity).
///
/// Handle limit: a handle can name a value other than the one it was issued for only after the 32-bit
/// generation of its slot wraps, that is after 4294967296 frees of that single slot.
///
/// What this type does not provide: zeroing or initialization of element memory beyond the values you
/// store, destruction of elements (`Element` must be `BitwiseCopyable`, plain bytes with no references),
/// and thread safety.
@safe public struct Pool<Element: BitwiseCopyable>: ~Copyable {
    @usableFromInline internal let base: UnsafeMutableRawPointer
    @usableFromInline internal let elements: UnsafeMutablePointer<Element>
    @usableFromInline internal let generations: UnsafeMutablePointer<UInt32>
    @usableFromInline internal let occupied: UnsafeMutablePointer<Bool>
    /// The free list as a stack: `freeStack[freeCount - 1]` is the top.
    @usableFromInline internal let freeStack: UnsafeMutablePointer<UInt32>
    @usableFromInline internal var freeCount: Int

    /// The handle type of this pool.
    public typealias Handle = PoolHandle<Element>

    /// The number of slots, fixed at creation.
    public let capacity: Int

    /// The number of occupied slots.
    @inlinable public var count: Int { capacity - freeCount }

    /// Creates a pool with `capacity` slots. Slot 0 is the first to be allocated, then slot 1, and so on.
    /// - Throws: `invalidArgument` unless `capacity` is in 1...4294967295, `outOfMemory` if the memory
    ///   cannot be obtained.
    public init(capacity: Int) throws(PoolError) {
        guard Pool.isValidCapacity(capacity) else { throw .invalidArgument }

        // Layout: elements, then generations (UInt32), occupied flags (Bool), free stack (UInt32).
        // Every step is checked, so a request that does not fit in `Int` reports `outOfMemory`
        // instead of trapping (this matters where `Int` is 32 bits wide).
        guard let layout = Pool.layout(capacity: capacity) else { throw .outOfMemory }
        let generationsOffset = layout.generations
        let occupiedOffset = layout.occupied
        let freeStackOffset = layout.freeStack
        let total = layout.total

        let alignment = max(Block.minimumAlignment, MemoryLayout<Element>.alignment)
        guard let block = unsafe Block.allocate(byteCount: total, alignment: alignment) else {
            throw .outOfMemory
        }
        unsafe self.base = unsafe block
        self.capacity = capacity
        unsafe self.elements = unsafe block.bindMemory(to: Element.self, capacity: capacity)
        unsafe self.generations = unsafe (block + generationsOffset).bindMemory(to: UInt32.self, capacity: capacity)
        unsafe self.occupied = unsafe (block + occupiedOffset).bindMemory(to: Bool.self, capacity: capacity)
        unsafe self.freeStack = unsafe (block + freeStackOffset).bindMemory(to: UInt32.self, capacity: capacity)
        self.freeCount = capacity

        unsafe generations.initialize(repeating: 0, count: capacity)
        unsafe occupied.initialize(repeating: false, count: capacity)
        unsafe Pool.fillFreeStack(freeStack, capacity: capacity)
    }

    deinit {
        unsafe Block.release(base)
    }

    /// Specification section 4.3: 1...4294967295 (the largest index must fit in a 32-bit handle).
    internal static func isValidCapacity(_ capacity: Int) -> Bool {
        capacity >= 1 && UInt64(capacity) <= UInt64(UInt32.max)
    }

    /// Byte offsets of the four regions of the block and its total size, or nil if they do not fit in `Int`.
    internal static func layout(capacity: Int)
        -> (generations: Int, occupied: Int, freeStack: Int, total: Int)?
    {
        func alignUp(_ value: Int, to alignment: Int) -> Int? {
            let (padded, overflow) = value.addingReportingOverflow(alignment - 1)
            return overflow ? nil : padded & ~(alignment - 1)
        }
        let (elementBytes, o1) = MemoryLayout<Element>.stride.multipliedReportingOverflow(by: capacity)
        let (indexBytes, o2) = MemoryLayout<UInt32>.stride.multipliedReportingOverflow(by: capacity)
        guard !o1, !o2, let generations = alignUp(elementBytes, to: MemoryLayout<UInt32>.alignment) else {
            return nil
        }
        let (occupied, o3) = generations.addingReportingOverflow(indexBytes)
        let (flagsEnd, o4) = occupied.addingReportingOverflow(capacity)
        guard !o3, !o4, let freeStack = alignUp(flagsEnd, to: MemoryLayout<UInt32>.alignment) else { return nil }
        let (total, o5) = freeStack.addingReportingOverflow(indexBytes)
        guard !o5 else { return nil }
        return (generations, occupied, freeStack, total)
    }

    /// Puts every slot on the free stack with slot 0 on top.
    @usableFromInline internal static func fillFreeStack(_ stack: UnsafeMutablePointer<UInt32>, capacity: Int) {
        for k in 0..<capacity {
            unsafe stack[k] = UInt32(truncatingIfNeeded: capacity - 1 - k)
        }
    }

    /// Checks a handle and returns its slot index.
    @inlinable internal func slot(of handle: Handle) throws(PoolError) -> Int {
        // Compared as UInt64: where `Int` is 32 bits wide, `Int(handle.index)` would trap for an index of 2^31 or more.
        guard UInt64(handle.index) < UInt64(capacity) else { throw .invalidHandle }
        let i = Int(truncatingIfNeeded: handle.index)
        guard unsafe occupied[i], unsafe generations[i] == handle.generation else { throw .stale }
        return i
    }

    /// Stores `value` in the slot on top of the free list and returns a handle to it.
    /// - Throws: `full` if every slot is occupied.
    @inlinable public mutating func allocate(_ value: Element) throws(PoolError) -> Handle {
        guard freeCount > 0 else { throw .full }
        freeCount -= 1
        let i = unsafe Int(freeStack[freeCount])
        unsafe (elements + i).initialize(to: value)
        unsafe occupied[i] = true
        return unsafe Handle(index: UInt32(truncatingIfNeeded: i), generation: generations[i])
    }

    /// Frees the slot and returns the value it held. Its generation is incremented (wrapping), so every handle issued
    /// for it becomes stale.
    /// - Throws: `invalidHandle` if the index is out of range, `stale` if the slot is free or reused.
    @discardableResult
    @inlinable public mutating func free(_ handle: Handle) throws(PoolError) -> Element {
        let i = try slot(of: handle)
        let value = unsafe elements[i]
        unsafe occupied[i] = false
        unsafe generations[i] &+= 1
        unsafe freeStack[freeCount] = UInt32(truncatingIfNeeded: i)
        freeCount += 1
        return value
    }

    /// Returns the value of the slot. Does not change state.
    /// - Throws: `invalidHandle` or `stale`, as for `free`.
    @inlinable public func get(_ handle: Handle) throws(PoolError) -> Element {
        let i = try slot(of: handle)
        return unsafe elements[i]
    }

    /// Replaces the value of the slot. Does not change the generation.
    /// - Throws: `invalidHandle` or `stale`, as for `free`.
    @inlinable public mutating func set(_ handle: Handle, to value: Element) throws(PoolError) {
        let i = try slot(of: handle)
        unsafe elements[i] = value
    }

    @available(*, deprecated, renamed: "set(_:to:)")
    @inlinable public mutating func set(_ handle: Handle, _ value: Element) throws(PoolError) {
        try set(handle, to: value)
    }

    /// Unsafe mode: the value of the slot at `index`, with no check of occupancy or generation.
    /// Reading a free slot returns whatever bytes it holds; a slot that was never allocated holds bytes that were
    /// never initialized. `index` must be below `capacity`, which is not checked beyond a debug assertion.
    @unsafe @inlinable public func unsafeGet(at index: Int) -> Element {
        assert(index >= 0 && index < capacity, "index outside the pool")
        return unsafe elements[index]
    }

    /// Unsafe mode: stores `value` in the slot at `index`, with no check of occupancy or generation.
    /// Writing a free slot changes bytes that the next `allocate` will overwrite. `index` must be below `capacity`.
    @unsafe @inlinable public mutating func unsafeSet(at index: Int, to value: Element) {
        assert(index >= 0 && index < capacity, "index outside the pool")
        unsafe elements[index] = value
    }

    @available(*, deprecated, renamed: "unsafeGet(at:)")
    @unsafe @inlinable public func unsafeGet(index: Int) -> Element {
        unsafe unsafeGet(at: index)
    }

    @available(*, deprecated, renamed: "unsafeSet(at:to:)")
    @unsafe @inlinable public mutating func unsafeSet(index: Int, _ value: Element) {
        unsafe unsafeSet(at: index, to: value)
    }

    /// Frees every occupied slot, increments its generation (wrapping) and rebuilds the free list in its
    /// initial order. Every handle issued before is stale afterwards. O(capacity).
    @inlinable public mutating func reset() {
        for i in 0..<capacity where unsafe occupied[i] {
            unsafe occupied[i] = false
            unsafe generations[i] &+= 1
        }
        unsafe Pool.fillFreeStack(freeStack, capacity: capacity)
        freeCount = capacity
    }

    /// Test hook: sets a slot's generation so that the wrap rule can be tested without 2^32 operations.
    /// Internal on purpose, it is not part of the public API.
    internal mutating func setGenerationForTesting(slot: Int, to generation: UInt32) {
        unsafe generations[slot] = generation
    }
}
