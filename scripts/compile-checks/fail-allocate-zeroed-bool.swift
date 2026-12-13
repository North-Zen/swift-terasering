// expect-error: conform to 'FullyInhabited'
// allocateZeroed is limited to FullyInhabited types: all zero bits are a valid Bool (false), but not a valid value of
// every type (a non-optional pointer, an enum without a case for tag 0 in some layouts), so the rule is the same as for
// uninitialized memory. Use allocate(repeating: false, count:) for Bool.
import Terasering

func run() throws {
    let arena = try Arena(capacity: 16)
    let flags = try arena.allocateZeroed(Bool.self, count: 4)   // rejected: zeroed memory only for FullyInhabited types
    _ = flags.count
}
try run()
