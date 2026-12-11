// expect-error: lifetime-dependent variable 'view' escapes its scope
import Terasering

// A standard MutableSpan borrowed from an ArenaSpan cannot outlive it, so it cannot dodge the live-span counter.
func run() throws {
    var arena = try Arena(capacity: 64)
    var view: MutableSpan<UInt8>
    do {
        var s = try arena.allocate(UInt8.self, count: 4)
        view = s.mutableSpan   // rejected: the view depends on s, which ends at the end of this block
    }
    arena.reset()
    view[0] = 1
}
try run()
