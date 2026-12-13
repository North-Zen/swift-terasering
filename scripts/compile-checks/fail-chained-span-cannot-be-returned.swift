// expect-error: cannot return a ~Escapable result
import Terasering

func leak(_ arena: borrowing ChainedArena) throws -> ArenaSpan<UInt8> {   // rejected in client code:
    try arena.allocate(UInt8.self, count: 4)   // a span cannot leave the function that borrowed it
}
