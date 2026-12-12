// expect-error: lifetime-dependent variable 'view' escapes its scope
import Terasering

// A standard MutableSpan borrowed from an ArenaSpan cannot outlive it, so it cannot dodge the live-span counter.
func run() throws {
    var arena = try Arena(capacity: 64)
    var view: MutableSpan<UInt8>   // rejected (Swift 6.2.4 and 6.4.3 on Linux report it here)
    do {
        var s = try arena.allocate(UInt8.self, count: 4)
        view = s.mutableSpan   // rejected (Swift 6.2.3 on macOS reports it here): the view depends on s
    }
    arena.reset()
    view[0] = 1
}
try run()
