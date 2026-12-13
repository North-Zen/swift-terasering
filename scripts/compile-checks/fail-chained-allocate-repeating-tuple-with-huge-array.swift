// expect-error: conform to 'ArenaElement'
// The same refusal as fail-allocate-repeating-tuple-with-huge-array.swift, for ChainedArena: a tuple cannot conform to
// ArenaElement, so a tuple whose compiler size is wrong cannot be held.
import Terasering

func run() throws {
    guard #available(macOS 26, *) else { return }
    let arena = try ChainedArena(blockCapacity: 64)
    let pairs = try arena.allocate(repeating: (UInt8(0), Optional<InlineArray<536870912, UInt64>>.none), count: 1)   // rejected: not an ArenaElement
    _ = pairs.count
}
try run()
