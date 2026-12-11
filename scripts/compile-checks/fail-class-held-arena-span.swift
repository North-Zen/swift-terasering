// expect-error: escapes its scope
import Terasering

final class Holder {
    var arena: Arena
    init() throws { arena = try Arena(capacity: 64) }
}

func run() throws {
    let holder = try Holder()
    var span = try holder.arena.allocate(UInt8.self, count: 4)   // rejected: a class property is not a borrow the compiler can extend
    span[0] = 1
}
try run()
