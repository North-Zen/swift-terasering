// expect-error: lifetime-dependent value escapes its scope
import Terasering

// A LIMIT, not a protection: a closure (here the right side of `&&`) cannot capture an ArenaSpan declared with `let`
// when the arena is a `var` (Swift 6.2.3, 6.2.4, 6.4.3; declared with `var`, it compiles). docs/USAGE.md tells users
// to declare it with `var` or to read values into locals first. If this starts to compile, update USAGE.
func run() throws -> Bool {
    var arena = try Arena(capacity: 64)
    var ok = false
    do {
        var a = try arena.allocate(UInt8.self, count: 4)
        let b = try arena.allocate(UInt8.self, count: 4)   // read only, so `let`
        a[0] = 1
        ok = a[0] == 1 && b[0] < 255   // rejected: b is captured by the autoclosure of &&
    }
    arena.reset()
    return ok
}
print(try run())
