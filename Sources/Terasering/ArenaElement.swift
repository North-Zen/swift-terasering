/// A type whose values an `Arena` can hold in memory that the arena initialized (`allocate(repeating:count:)`).
///
/// `allocate(repeating:count:)` writes a copy of a valid value into every element before it returns the span, so no
/// uninitialized byte is ever read and the type may have invalid bit patterns: `Bool`, enums, optionals and structs of
/// such values are fine (unlike `FullyInhabited`). What the arena still needs is a size it can trust. The current Swift
/// compiler (6.2.4 and 6.4.3) computes the size of an `InlineArray` of 4 GiB or more modulo 2^32, and also the size of a
/// type that contains one (an `Optional`, a tuple, an enum payload, another `InlineArray`). Such a type is
/// `BitwiseCopyable` all the same, and a region of that wrong size would let safe code write past it. A generic function
/// cannot detect that for an arbitrary `BitwiseCopyable` type: a size computed modulo 2^32 looks like any other size.
/// So the arena takes only types that conform to this protocol, and checks the sizes of the library's own
/// conformances.
///
/// Limit (Measured, Swift 6.4.3, macOS, debug and release): an `InlineArray` whose count is 2^32 or more is, at run
/// time, the same type as the one whose count is the count modulo 2^32 (`InlineArray<4294967297, UInt8>.self` passed to
/// a generic function is `InlineArray<1, UInt8>`). Code that is not specialized, which in a debug build is all generic
/// code, cannot see the real count, so neither this check nor `FullyInhabited`'s can refuse such a type there. The
/// check works where `allocate` is specialized for the type (a release build that calls it with the concrete type).
/// Never use an `InlineArray` with a count of 2^32 or more. With a count below 2^32 every build is safe: the check
/// refuses the type where `allocate` is specialized, and elsewhere the run time computes the real size, so the region
/// is that large or the request fails with `full` (Measured: `hugeInlineArrayIsRefused`, debug and release).
///
/// The library conforms `Bool`, the integer and floating point types, `Optional` and `InlineArray` (the last two when
/// their element conforms, with the size checked by `hasValidArenaLayout`). Conform your own type with one line:
///
///     enum Direction { case north, east, south, west }
///     extension Direction: ArenaElement {}
///
/// The conformance is your promise that the type contains no `InlineArray` of 4 GiB or more; the compiler cannot check
/// it. Nothing else is promised: any bit pattern rules of the type stay with the compiler, because the arena only
/// stores values that the type itself produced.
///
/// `ArenaElement` and `FullyInhabited` are separate protocols (a type of your own can conform to both): making one
/// refine the other would make every conditional conformance to `FullyInhabited`, such as
/// `extension SIMD4: @retroactive FullyInhabited where Scalar == Float {}`, fail to compile (Measured, Swift 6.4.3).
public protocol ArenaElement: BitwiseCopyable {
    /// False when the compiler's size for this type is known to be wrong, so `allocate(repeating:count:)` must refuse
    /// it. The default is true; only the library's `InlineArray` and `Optional` conformances compute it. Do not
    /// implement it yourself. (It is not named `hasValidLayout`, so that `Int.hasValidLayout` and the like stay
    /// unambiguous for a type that conforms to both protocols.)
    static var hasValidArenaLayout: Bool { get }
}

extension ArenaElement {
    @inlinable public static var hasValidArenaLayout: Bool { true }
}

/// An `InlineArray` can be held in initialized arena memory when its element can, if the compiler computed its size
/// right.
@available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *)
extension InlineArray: ArenaElement where Element: ArenaElement {
    /// True when the size is `count` times the element's stride. The current Swift compiler computes the size of an
    /// `InlineArray` of 4 GiB or more modulo 2^32, and then this is false.
    @inlinable public static var hasValidArenaLayout: Bool {
        guard Element.hasValidArenaLayout else { return false }
        guard Self.count > 0 else { return true }
        let (bytes, overflow) = MemoryLayout<Element>.stride.multipliedReportingOverflow(by: Self.count)
        return !overflow && bytes == MemoryLayout<Self>.stride
    }
}

/// An `Optional` can be held in initialized arena memory when its wrapped type can. An optional of an `InlineArray` of
/// 4 GiB or more has a wrong size too, and its `nil` value can be made without touching the array, so this matters.
extension Optional: ArenaElement where Wrapped: ArenaElement {
    /// True when the wrapped type's size is trusted and the optional is at least as large as the wrapped type. The
    /// second test is for a wrapped type just under 4 GiB, whose optional would reach 4 GiB: a size computed modulo
    /// 2^32 is below 2^32, so it would be smaller than the wrapped size (Assessment: not measured, because the compiler
    /// crashes on the types that would show it, such as `InlineArray<4294967295, UInt8>`).
    @inlinable public static var hasValidArenaLayout: Bool {
        Wrapped.hasValidArenaLayout && MemoryLayout<Self>.size >= MemoryLayout<Wrapped>.size
    }
}

extension Bool: ArenaElement {}
extension Int8: ArenaElement {}
extension Int16: ArenaElement {}
extension Int32: ArenaElement {}
extension Int64: ArenaElement {}
extension Int: ArenaElement {}
extension UInt8: ArenaElement {}
extension UInt16: ArenaElement {}
extension UInt32: ArenaElement {}
extension UInt64: ArenaElement {}
extension UInt: ArenaElement {}
extension Float: ArenaElement {}
extension Double: ArenaElement {}
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) extension Int128: ArenaElement {}
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) extension UInt128: ArenaElement {}
