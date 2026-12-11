// expect-error: data race
import Terasering

func run() throws {
    let arena = try Arena(capacity: 16)
    Task.detached { _ = arena.used }   // rejected: the arena moves into the task, and
    _ = arena.used                     // it is still used here, so two threads could touch it
}
try run()
