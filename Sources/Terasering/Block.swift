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

    static func release(_ block: UnsafeMutableRawPointer) {
        unsafe free(block)
    }
}
