// expect: compile
// run-traps: first span read back
// The same as trap-actor-reentrancy.swift, with the arena in a `@MainActor` static: another main actor task resets it
// during the first task's `await`. `reset()` must stop the program.
import Terasering

@MainActor enum Shared { static var arena = try! Arena(capacity: 64) }

@MainActor func first(started: AsyncStream<Void>.Continuation, gate: AsyncStream<Void>) async throws -> UInt8 {
    var span = try Shared.arena.allocate(UInt8.self, count: 8)
    span[0] = 1
    started.yield()
    for await _ in gate { break }              // the main actor is free here; second() runs
    return span[0]
}
@MainActor func second() throws {
    Shared.arena.reset()                       // must trap: the span in first() is alive
    var other = try Shared.arena.allocate(UInt8.self, count: 8)
    other[0] = 99
}
@MainActor func main() async throws {
    let (startedStream, started) = AsyncStream<Void>.makeStream()
    let (gate, open) = AsyncStream<Void>.makeStream()
    async let a = first(started: started, gate: gate)
    for await _ in startedStream { break }
    try second()
    open.yield()
    print("first span read back: \(try await a)")
}
try await main()
