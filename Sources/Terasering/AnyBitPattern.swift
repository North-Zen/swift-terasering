/// A type for which every bit pattern of its size is a valid value.
///
/// `Arena` hands out memory that is not initialized (specification section 3.2). In safe mode the caller can read
/// such memory, so the element type must have no invalid bit patterns: a `Bool` whose byte is 5, an enum whose tag
/// is out of range or a non-optional pointer that is null would be undefined behavior to read. `Bool`, enums and
/// pointers are therefore not `AnyBitPattern`, and `Arena.allocate(_:count:)` does not accept them. The integer and
/// floating point types conform.
///
/// Conforming your own type is a promise that the compiler cannot check, and it does not ask you to acknowledge it
/// (Measured: a conformance without any marker compiled with strict memory safety and warnings as errors; marking the
/// protocol `@unsafe` did not change that, and it made every call of `allocate` in strict memory safety code need an
/// `unsafe` marker). The safety of safe mode therefore holds only for conformances that keep the promise:
///
///     struct Point { var x: Float; var y: Float }
///     extension Point: AnyBitPattern {}
///
/// Conform only a type whose stored properties all have no invalid bit patterns (integers, floating point numbers,
/// SIMD vectors and structs made only of such types). Alignment above 16 is rejected by `allocate` at run time.
public protocol AnyBitPattern: BitwiseCopyable {}

extension Int8: AnyBitPattern {}
extension Int16: AnyBitPattern {}
extension Int32: AnyBitPattern {}
extension Int64: AnyBitPattern {}
extension Int: AnyBitPattern {}
extension UInt8: AnyBitPattern {}
extension UInt16: AnyBitPattern {}
extension UInt32: AnyBitPattern {}
extension UInt64: AnyBitPattern {}
extension UInt: AnyBitPattern {}
extension Float: AnyBitPattern {}
extension Double: AnyBitPattern {}
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) extension Int128: AnyBitPattern {}
@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) extension UInt128: AnyBitPattern {}

// SIMD vectors are not listed. The standard library does not make the generic vector types BitwiseCopyable, and a
// type cannot conform to one protocol once per scalar type. If you need one, add it yourself:
//     extension SIMD4<Float>: AnyBitPattern {}
