// expect-error: conform to 'FullyInhabited'
import Terasering

func run() throws {
    let arena = try Arena(capacity: 16)
    let flags = try arena.allocate(Bool.self, count: 4)   // rejected: a Bool could hold an invalid byte
    _ = flags.count
}
try run()
