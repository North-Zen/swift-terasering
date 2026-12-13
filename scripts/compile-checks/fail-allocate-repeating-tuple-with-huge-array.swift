// expect-error: conform to 'ArenaElement'
// Why not every BitwiseCopyable type: this tuple is BitwiseCopyable, and the compiler computes its size modulo 2^32
// (Measured, Swift 6.4.3: 1 byte instead of 4 GiB + 8), with a value that can be made without touching the array. A
// tuple cannot conform to a protocol, so it is refused, and with it the hole.
import Terasering

func run() throws {
    guard #available(macOS 26, *) else { return }
    let arena = try Arena(capacity: 64)
    let pairs = try arena.allocate(repeating: (UInt8(0), Optional<InlineArray<536870912, UInt64>>.none), count: 1)   // rejected: not an ArenaElement
    _ = pairs.count
}
try run()
