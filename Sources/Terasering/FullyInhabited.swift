/// A type for which every bit pattern of its size is a valid value.
///
/// `Arena` hands out memory that is not initialized (specification section 3.2). In safe mode the caller can read
/// such memory, so the element type must have no invalid bit patterns: a `Bool` whose byte is 5, an enum whose tag
/// is out of range or a non-optional pointer that is null would be undefined behavior to read. `Bool`, enums and
/// pointers are therefore not `FullyInhabited`, and `Arena.allocate(_:count:)` does not accept them. The integer and
/// floating point types of the standard library conform.
///
/// Conforming your own type is a promise that the compiler cannot check, and it does not ask you to acknowledge it
/// (Measured: a conformance without any marker compiled with strict memory safety and warnings as errors; marking the
/// protocol `@unsafe` did not change that, and it made every call of `allocate` in strict memory safety code need an
/// `unsafe` marker). The safety of safe mode therefore holds only for conformances that keep the promise:
///
///     struct Point { var x: Float; var y: Float }
///     extension Point: FullyInhabited {}
///
/// Conform only a type whose stored properties are all fully inhabited (integers, floating point numbers and structs
/// made only of such types). Padding bytes between stored properties are fine: they are never read as a value.
/// `allocate` currently rejects types whose alignment is above 16, at run time.
///
/// A type from another module, such as `SIMD4<Float>`, can be conformed with `@retroactive`:
///
///     extension SIMD4: @retroactive FullyInhabited where Scalar == Float {}
///
/// Never conform an `InlineArray` of 4 GiB or more, or a type that contains one. Swift (6.2.4 and 6.4.3) computes
/// the size of such a type modulo 2^32, so the arena reserves a few bytes while the type's subscript indexes far past
/// them (Measured: heap-buffer-overflow; `scripts/compile-checks/known-hole-huge-inline-array.swift`).
public protocol FullyInhabited: BitwiseCopyable {}

extension Int8: FullyInhabited {}
extension Int16: FullyInhabited {}
extension Int32: FullyInhabited {}
extension Int64: FullyInhabited {}
extension Int: FullyInhabited {}
extension UInt8: FullyInhabited {}
extension UInt16: FullyInhabited {}
extension UInt32: FullyInhabited {}
extension UInt64: FullyInhabited {}
extension UInt: FullyInhabited {}
extension Float: FullyInhabited {}
extension Double: FullyInhabited {}
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) extension Int128: FullyInhabited {}
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) extension UInt128: FullyInhabited {}
