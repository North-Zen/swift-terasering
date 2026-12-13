// expect: compile
// strict-memory-safety
// The initializing allocation needs no `unsafe` marker in a client built with strict memory safety and warnings as
// errors, as for the rest of safe mode.
import Terasering

enum Mode { case idle, busy }
extension Mode: ArenaElement {}

func run() throws -> Int {
    let arena = try Arena(capacity: 256)
    var modes = try arena.allocate(repeating: Mode.idle, count: 8)
    modes[3] = .busy
    let zeros = try arena.allocateZeroed(Int32.self, count: 8)
    let flags = try arena.allocate(repeating: false, count: 8)
    return (modes[3] == .busy ? 1 : 0) + Int(zeros[7]) + (flags[0] ? 1 : 0)
}
print(try run())
