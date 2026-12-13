// expect: compile
// run-traps: first span read back
// trap-actor-reentrancy.swift for ChainedArena: an arena stored in an actor, one call keeps a span (in a chained
// block) across an `await` while a second call resets the arena. The compiler cannot see this; reset() must trap.
import Terasering

actor Encoder {
    var arena = try! ChainedArena(blockCapacity: 16)
    func first(started: AsyncStream<Void>.Continuation, gate: AsyncStream<Void>) async throws -> UInt8 {
        var span = try arena.allocate(UInt8.self, count: 32)   // does not fit in 16: a second block
        span[0] = 1
        started.yield()
        for await _ in gate { break }          // the actor is free here; second() runs
        return span[0]
    }
    func second() throws {
        arena.reset()                          // must trap: the span in first() is alive
        var other = try arena.allocate(UInt8.self, count: 32)
        other[0] = 99
    }
}

let e = Encoder()
let (startedStream, started) = AsyncStream<Void>.makeStream()
let (gate, open) = AsyncStream<Void>.makeStream()
async let a = e.first(started: started, gate: gate)
for await _ in startedStream { break }
try await e.second()
open.yield()
print("first span read back: \(try await a)")
