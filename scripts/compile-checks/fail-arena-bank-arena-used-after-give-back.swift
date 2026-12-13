// expect-error: 'arena' used after consume
import Terasering

func run(_ bank: ArenaBank) throws {
    let arena = try bank.take()          // rejected (reported at the declaration): 'arena' used after consume
    bank.giveBack(arena)
    _ = arena.used                       // the use: the arena went back to the bank, another task may hold it now
}
