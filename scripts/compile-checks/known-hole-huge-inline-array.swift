// expect: compile
// KNOWN HOLE in Swift itself (found 2026-12-12; Swift 6.2.4 and 6.4.3). The size of an InlineArray of 4 GiB or more
// wraps: MemoryLayout<InlineArray<536870912, UInt64>>.size is 0, and InlineArray<2305843009213693953, UInt64> has
// size 8, while its subscript still accepts indices up to its full count in release builds. The conformance below is
// truthful (every bit pattern of integers is valid), so the arena hands out an 8 byte region that the subscript then
// indexes far past (AddressSanitizer: heap-buffer-overflow). Rule: never conform an InlineArray of 4 GiB or more, or a
// type that contains one, to FullyInhabited. Only built here, not run. If the compiler starts to refuse it, or the
// size becomes right, update FullyInhabited.swift, docs/SAFETY.md, USAGE and STABILITY.
import Terasering

@available(macOS 26.0, *)
extension InlineArray: @retroactive FullyInhabited where Element: FullyInhabited {}

@available(macOS 26.0, *)
func overflow() throws {
    typealias Huge = InlineArray<2305843009213693953, UInt64>
    let arena = try Arena(capacity: 64)
    var s = try arena.allocate(Huge.self, count: 1)   // an 8 byte span
    var ms = s.mutableSpan
    ms[0][20] = 0x4141                                // past the arena block
}
