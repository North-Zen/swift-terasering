// expect-error: conform to 'FullyInhabited'
import Terasering

func run() throws {
    let arena = try ChainedArena(blockCapacity: 16)
    let links = try arena.allocateZeroed(UnsafeRawPointer.self, count: 2)   // rejected: zero bits are not a valid pointer
    _ = links.count
}
try run()
