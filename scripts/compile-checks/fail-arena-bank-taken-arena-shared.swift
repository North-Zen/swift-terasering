// expect-error: data race
import Terasering

func run(_ bank: ArenaBank) throws {
    let arena = try bank.take()
    Task.detached { _ = arena.used }     // rejected: the arena moves into the task, and
    _ = arena.used                       // it is still used here, so two threads could touch it
    bank.giveBack(arena)
}
