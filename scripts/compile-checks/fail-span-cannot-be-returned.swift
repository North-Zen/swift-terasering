// expect-error: cannot return a ~Escapable result
import Terasering

func leak(_ arena: borrowing Arena) throws -> MutableSpan<UInt8> {
    try arena.allocate(UInt8.self, count: 4)   // rejected in client code: a span cannot leave the function that borrowed it
}
