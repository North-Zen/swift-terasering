// expect: compile
// run-traps: first span read back
// The hole found on 2026-12-11 (Swift 6.2.4 and 6.4.3, Terasering 0.3.0): an arena stored in an actor let one call
// keep a span across an `await` while a second call to the same actor reset the arena and allocated again; the first
// span then read the second allocation's byte. The compiler cannot see this (exclusivity is checked per task), so
// it still compiles. Since the live-span counter, `reset()` must stop the program before the first span reads back.
import Terasering

actor Encoder {
    var arena = try! Arena(capacity: 64)
    func first() async throws -> UInt8 {
        let span = try arena.allocate(UInt8.self, count: 8)
        span[0] = 1
        try await Task.sleep(for: .milliseconds(100))   // the actor is free here; second() runs
        return span[0]
    }
    func second() throws {
        arena.reset()
        let other = try arena.allocate(UInt8.self, count: 8)
        other[0] = 99
    }
}

let e = Encoder()
async let a = e.first()
try await Task.sleep(for: .milliseconds(20))
try await e.second()
print("first span read back: \(try await a)")
