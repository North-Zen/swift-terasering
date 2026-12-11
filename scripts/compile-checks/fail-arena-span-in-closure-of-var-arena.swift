// expect-error: lifetime-dependent value escapes its scope
import Terasering

// A LIMIT, not a protection: a closure (here the right side of `&&`) cannot capture an ArenaSpan of a `var` arena.
// docs/USAGE.md tells users to read values into locals first. If this starts to compile, update USAGE.
func run() throws -> Bool {
    var arena = try Arena(capacity: 64)
    var ok = false
    do {
        var a = try arena.allocate(UInt8.self, count: 4)
        var b = try arena.allocate(UInt8.self, count: 4)
        a[0] = 1; b[0] = 2
        ok = a[0] == 1 && b[0] == 2   // rejected: b is captured by the autoclosure of &&
    }
    arena.reset()
    return ok
}
print(try run())
