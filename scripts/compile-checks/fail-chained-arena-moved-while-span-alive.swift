// expect-error: borrowed by a non-Escapable type
import Terasering

func run() throws {
    let arena = try ChainedArena(blockCapacity: 16)
    var span = try arena.allocate(UInt8.self, count: 4)
    let other = arena            // rejected: the span borrows the arena, so it cannot be moved (or ended)
    span[0] = 1
    _ = other.used
}
try run()
