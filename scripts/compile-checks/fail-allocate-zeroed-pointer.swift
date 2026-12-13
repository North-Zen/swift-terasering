// expect-error: conform to 'FullyInhabited'
// All zero bits are not a valid non-optional pointer, so allocateZeroed refuses pointer types.
import Terasering

func run() throws {
    let arena = try Arena(capacity: 64)
    let pointers = try arena.allocateZeroed(UnsafeRawPointer.self, count: 2)   // rejected: a zero pointer is invalid
    _ = pointers.count
}
try run()
