import Testing
import Synchronization
import Dispatch
@testable import Terasering

/// The address of an arena's block, to tell arenas apart.
private func blockOf(_ arena: borrowing Arena) -> UInt { UInt(bitPattern: unsafe arena.base) }

/// Blocks that are out right now. `enter` fails if a block is already out: two holders of one arena.
private final class OutSet: Sendable {
    private let blocks = Mutex<Set<UInt>>([])
    private let doubles = Atomic<Int>(0)
    func enter(_ block: UInt) { if !blocks.withLock({ $0.insert(block).inserted }) { doubles.add(1, ordering: .relaxed) } }
    func leave(_ block: UInt) { _ = blocks.withLock { $0.remove(block) } }
    var doubleHandouts: Int { doubles.load(ordering: .relaxed) }
}

/// Fills a fresh arena with a pattern that only `id` writes, optionally suspends, and checks the pattern.
/// Returns the number of values that another holder changed (0 if the arena was not shared).
private func fillAndCheck(_ arena: inout Arena, id: UInt64, out: OutSet) -> Int {
    let block = blockOf(arena)
    out.enter(block)
    defer { out.leave(block) }
    var damaged = arena.used == 0 ? 0 : 1          // a shared arena would show another holder's allocation
    var span = try! arena.allocate(UInt64.self, count: 64)
    for i in span.indices { span[i] = id &* 1_000_003 &+ UInt64(i) }
    for i in span.indices where span[i] != id &* 1_000_003 &+ UInt64(i) { damaged += 1 }
    return damaged
}

private actor Worker {
    let bank: ArenaBank
    var calls = 0
    init(bank: ArenaBank) { self.bank = bank }

    /// Holds a span across a suspension while other calls to this actor run and use the bank too.
    func work(id: UInt64, out: OutSet) async throws -> Int {
        try await bank.withArena { (arena: inout Arena) async -> Int in
            calls += 1                                   // the closure runs on the actor: its state is reachable
            let block = blockOf(arena)
            out.enter(block)
            var damaged = arena.used == 0 ? 0 : 1
            var span = try! arena.allocate(UInt64.self, count: 32)
            for i in span.indices { span[i] = id &+ UInt64(i) }
            await Task.yield()                           // other calls run here and take other arenas
            for i in span.indices where span[i] != id &+ UInt64(i) { damaged += 1 }
            out.leave(block)
            return damaged
        }
    }
}

@Suite struct ArenaBankTests {
    @Test func refusesInvalidArguments() {
        #expect(throws: ArenaError.invalidArgument) { _ = try ArenaBank(arenaCapacity: 0, spares: 1) }
        #expect(throws: ArenaError.invalidArgument) { _ = try ArenaBank(arenaCapacity: 64, spares: -1) }
        #expect(throws: ArenaError.invalidArgument) { _ = try ArenaBank(arenaCapacity: 64, spares: 1, limit: 0) }
        #expect(throws: ArenaError.invalidArgument) { _ = try ArenaBank(arenaCapacity: 64, spares: Int.max) }
    }

    @Test func createsTheSparesUpFront() throws {
        let bank = try ArenaBank(arenaCapacity: 128, spares: 3)
        #expect(bank.spareCount == 3 && bank.outCount == 0)
        #expect(bank.arenaCapacity == 128 && bank.spareLimit == 3 && bank.limit == nil)
    }

    @Test func reusesAnArenaThatCameBackAndResetsIt() throws {
        let bank = try ArenaBank(arenaCapacity: 128, spares: 1)
        var a = try bank.take()
        #expect(a.capacity == 128 && a.used == 0)
        #expect(bank.spareCount == 0 && bank.outCount == 1)
        let first = blockOf(a)
        _ = try a.allocateOffset(byteCount: 40, alignment: 8)
        bank.giveBack(a)
        #expect(bank.spareCount == 1 && bank.outCount == 0)
        let b = try bank.take()
        #expect(blockOf(b) == first)                    // the same block, so no new allocation
        #expect(b.used == 0)                            // reset on the way back
        bank.giveBack(b)
    }

    @Test func createsNewArenasWhenNoneIsSpareAndReleasesTheExtra() throws {
        let bank = try ArenaBank(arenaCapacity: 64, spares: 1)
        let a = try bank.take()
        let b = try bank.take()                         // no spare: a new arena
        let c = try bank.take()
        // Read the addresses first: one closure that captured a, b and c would put them in one region, and then
        // giving one back with `sending` while the others stay here would not compile.
        let ba = blockOf(a), bb = blockOf(b), bc = blockOf(c)
        #expect(ba != bb && bb != bc && ba != bc)
        #expect(bank.outCount == 3 && bank.spareCount == 0)
        bank.giveBack(a)
        bank.giveBack(b)                                // no room among the spares: released
        bank.giveBack(c)
        #expect(bank.outCount == 0 && bank.spareCount == 1)
    }

    @Test func limitIsAHardLimit() throws {
        let bank = try ArenaBank(arenaCapacity: 64, spares: 0, limit: 2)
        let a = try bank.take()
        let b = try bank.take()
        #expect(throws: ArenaBankError<Never>.exhausted) { _ = try bank.take() }
        #expect(bank.outCount == 2)
        bank.giveBack(a)
        let c = try bank.take()
        bank.giveBack(b)
        bank.giveBack(c)
        #expect(bank.outCount == 0 && bank.spareCount == 0)
    }

    @Test func outOfMemoryLeavesNothingOut() throws {
        let bank = try ArenaBank(arenaCapacity: Int.max - 64, spares: 0)
        #expect(throws: ArenaBankError<Never>.outOfMemory) { _ = try bank.take() }
        #expect(bank.outCount == 0)
    }

    @Test func anArenaOfAnotherCapacityIsNotKept() throws {
        let bank = try ArenaBank(arenaCapacity: 64, spares: 1)
        let mine = try bank.take()
        bank.giveBack(try Arena(capacity: 32))          // not from this bank: released, counted as a return
        #expect(bank.spareCount == 0 && bank.outCount == 0)
        bank.giveBack(mine)
        #expect(bank.spareCount == 1 && bank.outCount == 0)
        bank.giveBack(try Arena(capacity: 64))          // more returns than spares: released
        #expect(bank.spareCount == 1 && bank.outCount == 0)
    }

    @Test func withArenaGivesTheArenaBack() throws {
        let bank = try ArenaBank(arenaCapacity: 256, spares: 1, limit: 1)
        let sum = try bank.withArena { (arena: inout Arena) throws(ArenaError) -> UInt64 in
            var s = try arena.allocate(UInt64.self, count: 4)
            for i in s.indices { s[i] = UInt64(i) }
            return s[0] + s[1] + s[2] + s[3]
        }
        #expect(sum == 6)
        #expect(bank.spareCount == 1 && bank.outCount == 0)
        let used = try bank.withArena { (arena: inout Arena) -> Int in arena.used }
        #expect(used == 0)
    }

    @Test func withArenaGivesTheArenaBackWhenTheBodyThrows() throws {
        let bank = try ArenaBank(arenaCapacity: 16, spares: 1, limit: 1)
        do {
            _ = try bank.withArena { (arena: inout Arena) throws(ArenaError) -> Int in
                _ = try arena.allocate(UInt8.self, count: 100)
                return 0
            }
            Issue.record("expected an error")
        } catch {
            #expect(error == .body(.full))
        }
        #expect(bank.spareCount == 1 && bank.outCount == 0)
        #expect(try bank.withArena { (arena: inout Arena) -> Int in arena.used } == 0)   // limit 1: it came back
    }

    @Test func withArenaDoesNotRunTheBodyWhenExhausted() throws {
        let bank = try ArenaBank(arenaCapacity: 16, spares: 0, limit: 1)
        let held = try bank.take()
        var ran = false
        do {
            _ = try bank.withArena { (_: inout Arena) -> Int in ran = true; return 0 }
            Issue.record("expected an error")
        } catch {
            #expect(error == .exhausted)
        }
        #expect(!ran)
        bank.giveBack(held)
    }

    @Test func asyncWithArenaInAnActorAcrossAwait() async throws {
        let bank = try ArenaBank(arenaCapacity: 1024, spares: 2)
        let worker = Worker(bank: bank)
        let out = OutSet()
        let damaged = try await withThrowingTaskGroup(of: Int.self) { group in
            for id in 0..<16 { group.addTask { try await worker.work(id: UInt64(id) << 32, out: out) } }
            return try await group.reduce(0, +)
        }
        #expect(damaged == 0 && out.doubleHandouts == 0)
        #expect(await worker.calls == 16)
        #expect(bank.outCount == 0 && bank.spareCount == 2)
    }

    /// Many tasks use one bank at the same time. A bank that handed one arena to two tasks would show up three ways:
    /// a block that is out twice, an arena that is not empty when it is handed out, or a pattern another task changed.
    @Test func stressManyTasks() async throws {
        let bank = try ArenaBank(arenaCapacity: 4096, spares: 8)
        let out = OutSet()
        let damaged = try await withThrowingTaskGroup(of: Int.self) { group in
            for task in 0..<64 {
                group.addTask {
                    var damaged = 0
                    for round in 0..<200 {
                        let id = UInt64(task) << 32 | UInt64(round)
                        damaged += try await bank.withArena { (arena: inout Arena) async -> Int in
                            let block = blockOf(arena)
                            out.enter(block)
                            var bad = arena.used == 0 ? 0 : 1
                            var span = try! arena.allocate(UInt64.self, count: 64)
                            for i in span.indices { span[i] = id &* 31 &+ UInt64(i) }
                            await Task.yield()
                            for i in span.indices where span[i] != id &* 31 &+ UInt64(i) { bad += 1 }
                            out.leave(block)
                            return bad
                        }
                    }
                    return damaged
                }
            }
            return try await group.reduce(0, +)
        }
        #expect(damaged == 0)
        #expect(out.doubleHandouts == 0)
        #expect(bank.outCount == 0 && bank.spareCount == 8)
    }

    /// The same from threads, with `take` and `giveBack` and no tasks.
    @Test func stressManyThreads() throws {
        let bank = try ArenaBank(arenaCapacity: 4096, spares: 4, limit: 16)
        let out = OutSet()
        let damaged = Atomic<Int>(0)
        DispatchQueue.concurrentPerform(iterations: 16) { thread in
            for round in 0..<2000 {
                var arena = try! bank.take()
                let bad = fillAndCheck(&arena, id: UInt64(thread) << 32 | UInt64(round), out: out)
                damaged.add(bad, ordering: .relaxed)
                bank.giveBack(arena)
            }
        }
        #expect(damaged.load(ordering: .relaxed) == 0)
        #expect(out.doubleHandouts == 0)
        #expect(bank.outCount == 0 && bank.spareCount == 4)
    }
}
