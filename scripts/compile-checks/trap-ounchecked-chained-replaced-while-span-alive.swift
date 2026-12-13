// expect: compile
// run-traps: first span read back
// build-flags: -Xswiftc -Ounchecked
// A ChainedArena in a global, replaced during an `await` while a span from it is alive: the old arena's end must trap
// (its blocks would be released under the span). Built with -Ounchecked for every module, the library included.
import Terasering

@MainActor enum Shared { static var arena = try! ChainedArena(blockCapacity: 16) }

@MainActor func first(started: AsyncStream<Void>.Continuation, gate: AsyncStream<Void>) async throws -> UInt8 {
    var span = try Shared.arena.allocate(UInt8.self, count: 32)
    span[0] = 1
    started.yield()
    for await _ in gate { break }              // the main actor is free here; second() runs
    return span[0]
}
@MainActor func second() throws {
    Shared.arena = try ChainedArena(blockCapacity: 16)   // must trap: the old arena ends while the span is alive
    var other = try Shared.arena.allocate(UInt8.self, count: 32)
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
