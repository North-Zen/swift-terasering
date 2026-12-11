// expect-error: overlapping accesses
import Terasering

@MainActor enum Shared { static var arena = try! Arena(capacity: 64) }

@MainActor func run() throws {
    var span = try Shared.arena.allocate(UInt8.self, count: 4)
    Shared.arena.reset()   // rejected: the span still borrows the arena
    span[0] = 1
}
try run()
