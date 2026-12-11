// expect: compile
// run-output: first span read back: 99
// KNOWN HOLE in safe mode (found in a real-use experiment, 2026-12-11; Swift 6.2.4 and 6.4.3). An arena stored in an
// actor (or in a global) lets one call keep a span across an `await` while a second call to the same actor resets the
// arena and allocates again. The compiler accepts it and nothing traps: the first span then reads the second
// allocation's bytes. Safe mode is only safe for an arena in a local variable or a parameter. If this check starts
// failing (the compiler refuses it, or the run traps), the hole is closed: update README, USAGE and STABILITY.
import Terasering

actor Encoder {
    var arena = try! Arena(capacity: 64)
    func first() async throws -> UInt8 {
        var span = try arena.allocate(UInt8.self, count: 8)
        span[0] = 1
        try await Task.sleep(for: .milliseconds(100))   // the actor is free here; second() runs
        return span[0]
    }
    func second() throws {
        arena.reset()
        var other = try arena.allocate(UInt8.self, count: 8)
        other[0] = 99
    }
}

let e = Encoder()
async let a = e.first()
try await Task.sleep(for: .milliseconds(20))
try await e.second()
print("first span read back: \(try await a)")
