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
/// `ArenaSpan<Element>` is the name for a `FullyInhabited` element type and `ArenaValues<Element>` the name for any
/// element type; both name the same type (`ArenaSpan` is a type alias), so `ArenaSpan<Int>` and `ArenaValues<Int>` are
/// interchangeable. The arena only makes spans whose memory is safe to read: `allocate(_:count:)` does not initialize
/// the memory and takes `FullyInhabited` types; `allocateZeroed(_:count:)` takes `FullyInhabited` types too;
/// `allocate(repeating:count:)` initializes every value and takes `ArenaElement` types (`Bool`, enums, optionals).
///
/// Why two names: up to 0.5.2 the type was `ArenaSpan<Element: FullyInhabited>`. Code that mentions `ArenaSpan<T>`
/// without stating `T: FullyInhabited` gets that requirement from the type, and relies on it (Measured, Swift 6.4.3: an
/// `extension ArenaSpan` that reads `Element.hasValidLayout`, or a function taking `ArenaSpan<T>` that calls
/// `allocate(T.self, count:)`, stops compiling when the constraint is relaxed). The alias keeps that code compiling.
@available(swift, introduced: 6.0, message: "Terasering needs Swift 6 language mode: in Swift 5 mode the compiler does not stop two threads from sharing an arena or a pool (docs/SAFETY.md)")
@safe public struct ArenaValues<Element: BitwiseCopyable>: ~Copyable, ~Escapable {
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
extension ArenaValues: Sendable {}

/// Memory from an `Arena` in safe mode whose element type is `FullyInhabited`: the result of `allocate(_:count:)`,
/// `allocateZeroed(_:count:)` and `allocateBytes(byteCount:alignment:)`. The same type as `ArenaValues<Element>`; see
/// there.
@available(swift, introduced: 6.0, message: "Terasering needs Swift 6 language mode: in Swift 5 mode the compiler does not stop two threads from sharing an arena or a pool (docs/SAFETY.md)")
public typealias ArenaSpan<Element: FullyInhabited> = ArenaValues<Element>
