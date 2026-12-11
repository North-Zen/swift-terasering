// expect-error: conform to 'FullyInhabited'
import Terasering

func run() throws {
    let arena = try Arena(capacity: 64)
    let pointers = try arena.allocate(UnsafeRawPointer.self, count: 2)   // rejected: a non-optional pointer must not be null
    _ = pointers.count
}
try run()
