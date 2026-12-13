// expect-error: does not conform to protocol 'FullyInhabited'
// ArenaSpan<Element> still means a FullyInhabited element type (a type alias of ArenaValues after 0.5.2); a span of Bool from
// allocate(repeating:count:) is an ArenaValues<Bool>.
import Terasering

func run() throws {
    let arena = try Arena(capacity: 16)
    let flags: ArenaSpan<Bool> = try arena.allocate(repeating: true, count: 4)   // rejected: Bool is not FullyInhabited
    _ = flags.count
}
try run()
