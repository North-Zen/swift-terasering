// expect-error: conform to 'Escapable'
import Terasering

func run(_ bank: ArenaBank) throws {
    // rejected on the next line: withArena returns only values that can escape, and a span cannot outlive its arena
    let span = try bank.withArena { (arena: inout Arena) throws(ArenaError) -> ArenaSpan<UInt8> in try arena.allocate(UInt8.self, count: 8) } // rejected
    _ = span.count
}
