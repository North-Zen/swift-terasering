// expect: compile
// run-output: ArenaBank: 32 tasks, 0 damaged, 0 out
import Terasering

// One bank shared by many tasks; each task gets its own arena, holds a span across an await, and checks its pattern.
actor Counter {
    var calls = 0
    let bank: ArenaBank
    init(bank: ArenaBank) { self.bank = bank }
    func work(id: UInt64) async throws(ArenaBankError<ArenaError>) -> Int {
        try await bank.withArena { (arena: inout Arena) async throws(ArenaError) -> Int in
            calls += 1                                   // actor state is reachable from the closure
            var span = try arena.allocate(UInt64.self, count: 16)
            for i in span.indices { span[i] = id &+ UInt64(i) }
            await Task.yield()
            var bad = 0
            for i in span.indices where span[i] != id &+ UInt64(i) { bad += 1 }
            return bad
        }
    }
}

// Moving a taken arena to another task with `sending` and back.
func fill(_ arena: consuming sending Arena) async -> sending Arena {
    _ = try? arena.allocate(UInt8.self, count: 8)
    return arena
}
func roundTrip(_ bank: ArenaBank) async throws {
    let moved = await fill(try bank.take())
    bank.giveBack(moved)
}

func main() async throws {
    let bank = try ArenaBank(arenaCapacity: 1024, spares: 4)
    let counter = Counter(bank: bank)
    let damaged = try await withThrowingTaskGroup(of: Int.self) { group in
        for id in 0..<32 { group.addTask { try await counter.work(id: UInt64(id) << 20) } }
        return try await group.reduce(0, +)
    }
    try await roundTrip(bank)
    print("ArenaBank: \(await counter.calls) tasks, \(damaged) damaged, \(bank.outCount) out")
}
try await main()
