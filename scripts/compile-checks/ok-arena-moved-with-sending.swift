// expect: compile
import Terasering

func work(_ arena: consuming sending Arena) async -> Int {
    arena.used
}

func run() async throws {
    let arena = try Arena(capacity: 64)
    _ = await work(arena)        // ownership moves, nothing else keeps a reference
}
