// expect-error: conform to 'FullyInhabited'
import Terasering

func run() throws {
    let arena = try ChainedArena(blockCapacity: 16)
    let flags = try arena.allocate(Bool.self, count: 4)   // rejected: uninitialized memory, and a Bool could hold an invalid byte
    _ = flags.count
}
try run()
