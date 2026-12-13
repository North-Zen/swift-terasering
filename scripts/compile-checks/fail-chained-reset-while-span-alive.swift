// expect-error: overlapping accesses
import Terasering

func run() throws {
    var arena = try ChainedArena(blockCapacity: 16)
    var span = try arena.allocate(UInt8.self, count: 64)   // in a second block
    arena.reset()                // rejected: the span still borrows the arena
    span[0] = 1
}
try run()
