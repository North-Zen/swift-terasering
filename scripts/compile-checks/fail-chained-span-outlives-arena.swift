// expect-error: escapes its scope
import Terasering

func run() throws {
    var span: ArenaSpan<UInt8>   // rejected: the span would outlive the arena it borrows
    do {
        let arena = try ChainedArena(blockCapacity: 16)
        span = try arena.allocate(UInt8.self, count: 64)   // the arena ends at the closing brace below
    }
    span[0] = 1
}
try run()
