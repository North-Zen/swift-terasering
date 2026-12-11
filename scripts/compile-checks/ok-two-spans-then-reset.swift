// expect: compile
import Terasering

func run() throws {
    var arena = try Arena(capacity: 64)
    do {
        var a = try arena.allocate(UInt64.self, count: 2)
        var b = try arena.allocate(UInt8.self, count: 3)   // two spans alive at once
        a[0] = 1
        b[0] = 2
    }
    arena.reset()                                           // fine: no span is alive here
}
try run()
