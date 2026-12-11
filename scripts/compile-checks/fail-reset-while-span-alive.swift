// expect-error: overlapping accesses
import Terasering

func run() throws {
    var arena = try Arena(capacity: 64)
    let span = try arena.allocate(UInt8.self, count: 4)
    arena.reset()                // rejected: the span still borrows the arena
    span[0] = 1
}
try run()
