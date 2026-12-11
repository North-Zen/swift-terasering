/// Memory from an `Arena` in safe mode: `count` values of `Element`, with checked indices.
///
/// An `ArenaSpan` cannot outlive the arena it came from and cannot be copied (the compiler enforces both). While one is
/// alive, `reset()` on its arena, and the end of the arena's life, are refused:
/// - at compile time, when the arena is a local variable or a parameter;
/// - at run time with a trap, in every other case. The arena's block counts the spans that are alive, and `reset()`
///   and the arena's `deinit` check that count. This is what covers an arena stored in an actor or in a global,
///   where another call can run during an `await` while a span is alive (found 2026-12-11; see docs/RESULTS.md,
///   section 12). The compiler does not see that case.
///
/// Read and write the values with the subscript, or borrow a standard `MutableSpan` (`mutableSpan`) or `Span`
/// (`span`) for code that takes those. A borrowed `MutableSpan` cannot outlive the `ArenaSpan`.
///
/// The memory is not initialized: each value is whatever bytes the block held, which is why `Element` must be
/// `FullyInhabited`.
@safe public struct ArenaSpan<Element: FullyInhabited>: ~Copyable, ~Escapable {
    /// The live-span counter in the arena's block header.
    @usableFromInline internal let live: UnsafeMutablePointer<Int>
    @usableFromInline internal let start: UnsafeMutablePointer<Element>
    /// The number of values.
    public let count: Int

    @_lifetime(borrow arena)
    @inlinable internal init(_ arena: borrowing Arena, start: UnsafeMutablePointer<Element>, count: Int) {
        unsafe self.live = unsafe arena.liveSpans
        unsafe self.start = start
        self.count = count
        unsafe self.live.pointee &+= 1
    }

    @inlinable deinit {
        unsafe live.pointee &-= 1
    }

    /// True when `count` is 0 (never, for a span the arena returned).
    @inlinable public var isEmpty: Bool { count == 0 }

    /// `0..<count`.
    @inlinable public var indices: Range<Int> { 0..<count }

    /// The value at `index`. Traps if `index` is not in `indices`.
    @inlinable public subscript(index: Int) -> Element {
        get {
            precondition(UInt(bitPattern: index) < UInt(bitPattern: count), "index out of range")
            return unsafe start[index]
        }
        nonmutating set {
            precondition(UInt(bitPattern: index) < UInt(bitPattern: count), "index out of range")
            unsafe start[index] = newValue
        }
    }

    /// The values as a standard `MutableSpan`, borrowed from this `ArenaSpan` (it cannot outlive it).
    @inlinable public var mutableSpan: MutableSpan<Element> {
        @_lifetime(&self) mutating get {
            unsafe _overrideLifetime(MutableSpan(_unsafeStart: start, count: count), mutating: &self)
        }
    }

    /// The values as a standard `Span`, borrowed from this `ArenaSpan` (it cannot outlive it).
    @inlinable public var span: Span<Element> {
        @_lifetime(borrow self) borrowing get {
            unsafe _overrideLifetime(Span(_unsafeStart: UnsafePointer(start), count: count), borrowing: self)
        }
    }
}
