// The C library is imported only for the aligned allocation below. Foundation is not used.
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(WASILibc)
import WASILibc
#elseif hasFeature(Embedded)
// Embedded Swift on a target with no C library module (bare metal). The Embedded Swift runtime itself needs the
// platform to provide `posix_memalign` and `free`, so the library declares the two functions instead of importing a
// module. The C signatures use `size_t`, an unsigned integer of pointer width, which is `UInt` here. (Where a C
// library module is imported instead, `size_t` arrives as `Int`; the wrapper below keeps the call in `Block` the same.)
@_extern(c, "posix_memalign")
internal func teraseringPosixMemalign(
    _ memptr: UnsafeMutablePointer<UnsafeMutableRawPointer?>, _ alignment: UInt, _ size: UInt) -> CInt
@_extern(c, "free")
internal func free(_ pointer: UnsafeMutableRawPointer?)

/// `posix_memalign` with the `Int` sizes that `Block.allocate` passes. Both are greater than 0 there.
internal func posix_memalign(
    _ memptr: UnsafeMutablePointer<UnsafeMutableRawPointer?>, _ alignment: Int, _ size: Int) -> CInt {
    unsafe teraseringPosixMemalign(memptr, UInt(bitPattern: alignment), UInt(bitPattern: size))
}
#else
#error("Terasering does not support this platform yet: it needs an aligned allocation that reports failure.")
#endif

/// Obtains and releases the single block an owner holds.
///
/// `posix_memalign` is used instead of the standard library allocator because it reports failure by
/// returning an error code, which lets creation report `outOfMemory` instead of stopping the program.
enum Block {
    /// Block start alignment promised by the specification (section 3.1).
    static let minimumAlignment = 16

    /// Returns a block of `byteCount` bytes aligned to `alignment`, or nil when it cannot be obtained.
    /// `alignment` must be a power of two and a multiple of the pointer size.
    static func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer? {
        var block: UnsafeMutableRawPointer? = nil
        guard unsafe posix_memalign(&block, alignment, byteCount) == 0 else { return nil }
        return unsafe block
    }

    /// The number of bytes (0 up to `alignment - 1`) to add to `address` to reach a multiple of `alignment`, a power of
    /// two. Used to place a block inside a region the caller provides.
    static func padding(toAlign address: UnsafeMutableRawPointer, to alignment: Int) -> Int {
        let mask = UInt(bitPattern: alignment) &- 1
        return Int(bitPattern: (0 &- UInt(bitPattern: address)) & mask)
    }

    static func release(_ block: UnsafeMutableRawPointer) {
        unsafe free(block)
    }
}
