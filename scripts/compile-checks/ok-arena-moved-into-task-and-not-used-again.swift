// expect: compile
import Terasering

func run() throws {
    let arena = try Arena(capacity: 16)
    Task.detached { _ = arena.used }   // a move: nothing else keeps a reference
}
try run()
