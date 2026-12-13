// expect-error: conform to 'FullyInhabited'
// An enum that conforms to ArenaElement can be initialized in the arena, but uninitialized allocation still refuses
// it: its bytes could be an invalid tag.
import Terasering

enum Side { case left, right }
extension Side: ArenaElement {}

func run() throws {
    let arena = try Arena(capacity: 16)
    let sides = try arena.allocate(Side.self, count: 4)   // rejected: ArenaElement is not FullyInhabited
    _ = sides.count
}
try run()
