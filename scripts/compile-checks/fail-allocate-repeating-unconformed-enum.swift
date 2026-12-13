// expect-error: conform to 'ArenaElement'
// allocate(repeating:count:) takes only ArenaElement types. An enum of your own is BitwiseCopyable, but it needs the
// one line `extension Phase: ArenaElement {}`, the promise that it holds no InlineArray of 4 GiB or more.
import Terasering

enum Phase { case start, stop }

func run() throws {
    let arena = try Arena(capacity: 16)
    let phases = try arena.allocate(repeating: Phase.start, count: 4)   // rejected: Phase does not conform
    _ = phases.count
}
try run()
