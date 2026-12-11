// expect: compile
import Terasering

// An arena in a static (global) variable can hand out spans: the access is checked statically in this module.
@MainActor enum Shared { static var arena = try! Arena(capacity: 64) }

@MainActor func run() throws -> UInt8 {
    var span = try Shared.arena.allocate(UInt8.self, count: 4)
    span[0] = 7
    return span[0]
}
print(try run())
