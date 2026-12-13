// expect-error: overlapping accesses to 'arena'
import Terasering

func run(_ bank: ArenaBank) throws {
    var arena = try bank.take()
    var span = try arena.allocate(UInt8.self, count: 8)
    bank.giveBack(arena)                 // rejected: a span still borrows the arena, so it cannot be moved
    span[0] = 1
}
