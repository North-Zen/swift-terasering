// expect-error: data race
import Terasering

func run() throws {
    let arena = try Arena(capacity: 16)
    Task.detached { _ = arena.used }   // the arena moves into the task
    _ = arena.used                     // rejected: it is still used here, so two threads could touch it
}
try run()
