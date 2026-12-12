/// Memory from an `Arena` in safe mode: `count` values of `Element`, with checked indices.
///
/// An `ArenaSpan` cannot outlive the arena it came from and cannot be copied (the compiler enforces both). While one is
/// alive, `reset()` on its arena, and the end of the arena's life, are refused:
/// - at compile time, when the arena is a local variable (or a parameter whose argument is a local);
/// - at run time with a trap, when the arena is stored in an actor or in a global and another call resets or replaces
///   it during an `await` while a span is alive (found 2026-12-11; see docs/RESULTS.md, section 12). The arena's
///   block counts the spans that are alive, and `reset()` and the arena's `deinit` check that count. The compiler
///   does not see that case.
///
/// Not covered: an actor that passes its stored arena to an `async` function and replaces it during that function's
/// `await`, while the function holds no span. That needs a compiler change (docs/SAFETY.md, "Open issue in the current Swift compiler").
///
/// These checks, and the index checks of the subscript, stay in a build with `-Ounchecked` (they do not use
/// `precondition`). The index checks of the standard `Span` and `MutableSpan` that `span` and `mutableSpan` return are
/// the standard library's own, and `-Ounchecked` removes those.
///
/// Read the values with the subscript (writing needs a `var`), or borrow a standard `MutableSpan` (`mutableSpan`) or
/// `Span` (`span`) for code that takes those. A borrowed view cannot outlive the `ArenaSpan`, and a write cannot
/// happen while a `Span` view is alive.
///
/// The memory is not initialized: each value is whatever bytes the block held, which is why `Element` must be
/// `FullyInhabited`.
@available(swift, introduced: 6.0, message: "Terasering needs Swift 6 language mode: in Swift 5 mode the compiler does not stop two threads from sharing an arena or a pool (docs/SAFETY.md)")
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
            if UInt(bitPattern: index) >= UInt(bitPattern: count) { teraseringTrap("index out of range") }
            return unsafe start[index]
        }
        @_lifetime(self: copy self) mutating set {
            if UInt(bitPattern: index) >= UInt(bitPattern: count) { teraseringTrap("index out of range") }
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

/// An `ArenaSpan` belongs to the task that made it.
@available(*, unavailable)
extension ArenaSpan: Sendable {}
