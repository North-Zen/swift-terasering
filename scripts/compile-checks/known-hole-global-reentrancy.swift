// expect: compile
// run-output: first span read back: 99
// KNOWN HOLE, the same as known-hole-actor-reentrancy.swift, with the arena in a `@MainActor` static: another main
// actor task resets it during the first task's `await`.
import Terasering

@MainActor enum Shared { static var arena = try! Arena(capacity: 64) }

@MainActor func first() async throws -> UInt8 {
    var span = try Shared.arena.allocate(UInt8.self, count: 8)
    span[0] = 1
    try await Task.sleep(for: .milliseconds(100))
    return span[0]
}
@MainActor func second() throws {
    Shared.arena.reset()
    var other = try Shared.arena.allocate(UInt8.self, count: 8)
    other[0] = 99
}
@MainActor func main() async throws {
    async let a = first()
    try await Task.sleep(for: .milliseconds(20))
    try second()
    print("first span read back: \(try await a)")
}
try await main()
