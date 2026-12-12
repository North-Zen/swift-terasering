// expect: compile
// run-traps: first span read back
// build-flags: -Xswiftc -Ounchecked
// trap-global-reentrancy.swift, built with -Ounchecked for every module, the library included. The live-span check in
// reset() must still stop the program (before 0.5.0 it was a precondition, which -Ounchecked removes).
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
