// expect-error: escaping closure captures 'inout' parameter 'arena'
import Terasering

func run(_ bank: ArenaBank) throws {
    try bank.withArena { (arena: inout Arena) in
        Task.detached { _ = arena.used }   // rejected: the lent arena cannot be captured by another task
    }
}
