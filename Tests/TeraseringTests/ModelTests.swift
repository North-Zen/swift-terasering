import Testing
@testable import Terasering

// Randomized comparison against simple reference models. The generator has a fixed seed, so a failure can be
// repeated. The models are written differently on purpose (plain arrays and a loop, wider integers).

/// SplitMix64, a small deterministic generator.
private struct Rng {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}

private func name(_ e: ArenaError?) -> String { e.map { "\($0)" } ?? "ok" }
private func name(_ e: PoolError?) -> String { e.map { "\($0)" } ?? "ok" }

@Suite struct ModelTests {
    @Test func arenaMatchesModel() throws {
        var rng = Rng(state: 0xA11CE)
        for round in 0..<300 {
            let capacity = 1 + rng.below(200)
            var arena = try Arena(capacity: capacity)
            var used: Int128 = 0
            for step in 0..<60 {
                if rng.below(15) == 0 {
                    arena.reset()
                    used = 0
                } else {
                    // Mostly sane arguments, sometimes invalid or huge ones.
                    var size = rng.below(40)
                    var align = [1, 2, 4, 8, 16][rng.below(5)]
                    switch rng.below(12) {
                    case 0: align = [0, 3, 5, 12, 32, -1][rng.below(6)]
                    case 1: size = [0, -3][rng.below(2)]
                    case 2: size = Int.max - rng.below(20)
                    default: break
                    }
                    // Reference model.
                    var expected: ArenaError? = nil
                    var expectedOffset = -1
                    if size <= 0 || align <= 0 || align > 16 || (align & (align - 1)) != 0 {
                        expected = .invalidArgument
                    } else {
                        var start = used
                        while start % Int128(align) != 0 { start += 1 }
                        let end = start + Int128(size)
                        if end > Int128(capacity) { expected = .full } else { expectedOffset = Int(start); used = end }
                    }
                    var got: ArenaError? = nil
                    var offset = -1
                    do { offset = try arena.allocateOffset(byteCount: size, alignment: align) } catch { got = error }
                    #expect(name(got) == name(expected), "round \(round) step \(step) size \(size) align \(align)")
                    if expected == nil { #expect(offset == expectedOffset, "round \(round) step \(step)") }
                }
                #expect(Int128(arena.used) == used, "round \(round) step \(step)")
            }
        }
    }

    private struct Slot { var value = 0; var occupied = false; var generation: UInt32 = 0 }

    @Test func poolMatchesModel() throws {
        var rng = Rng(state: 0xB0B)
        for round in 0..<300 {
            let capacity = 1 + rng.below(12)
            var pool = try Pool<Int>(capacity: capacity)
            var slots = [Slot](repeating: Slot(), count: capacity)
            var free = Array((0..<capacity).reversed())       // last element is the top
            var issued: [PoolHandle<Int>] = []                     // every handle ever issued, valid or not

            func refHandle() -> PoolHandle<Int> {
                switch rng.below(10) {
                case 0: return PoolHandle<Int>(index: UInt32(capacity + rng.below(3)), generation: 0)   // out of range
                case 1: return PoolHandle<Int>(index: UInt32(rng.below(capacity)), generation: UInt32(rng.below(4)))
                default: return issued.isEmpty ? PoolHandle<Int>(index: 0, generation: 0) : issued[rng.below(issued.count)]
                }
            }
            func refCheck(_ h: PoolHandle<Int>) -> PoolError? {
                let i = Int(h.index)
                if i >= capacity { return .invalidHandle }
                if !slots[i].occupied || slots[i].generation != h.generation { return .stale }
                return nil
            }

            for step in 0..<150 {
                let label = "round \(round) step \(step)"
                switch rng.below(8) {
                case 0, 1, 2:
                    let v = rng.below(1000)
                    var got: PoolError? = nil
                    var h = PoolHandle<Int>(index: 0, generation: 0)
                    do { h = try pool.allocate(v) } catch { got = error }
                    if let i = free.popLast() {
                        slots[i].value = v; slots[i].occupied = true
                        #expect(got == nil, "\(label)")
                        #expect(h == PoolHandle<Int>(index: UInt32(i), generation: slots[i].generation), "\(label)")
                        issued.append(h)
                    } else {
                        #expect(got == .full, "\(label)")
                    }
                case 3, 4:
                    let h = refHandle()
                    let expected = refCheck(h)
                    var got: PoolError? = nil
                    do { try pool.free(h) } catch { got = error }
                    #expect(name(got) == name(expected), "\(label)")
                    if expected == nil {
                        slots[Int(h.index)].occupied = false
                        slots[Int(h.index)].generation &+= 1
                        free.append(Int(h.index))
                    }
                case 5:
                    let h = refHandle()
                    let expected = refCheck(h)
                    var got: PoolError? = nil
                    var value = -1
                    do { value = try pool.get(h) } catch { got = error }
                    #expect(name(got) == name(expected), "\(label)")
                    if expected == nil { #expect(value == slots[Int(h.index)].value, "\(label)") }
                case 6:
                    let h = refHandle()
                    let v = rng.below(1000)
                    let expected = refCheck(h)
                    var got: PoolError? = nil
                    do { try pool.set(h, to: v) } catch { got = error }
                    #expect(name(got) == name(expected), "\(label)")
                    if expected == nil { slots[Int(h.index)].value = v }
                default:
                    if rng.below(4) == 0 {
                        pool.reset()
                        for i in 0..<capacity where slots[i].occupied {
                            slots[i].occupied = false
                            slots[i].generation &+= 1
                        }
                        free = Array((0..<capacity).reversed())
                    }
                }
                #expect(pool.count == slots.filter(\.occupied).count, "\(label)")
            }
        }
    }

    @Test func layoutReportsOverflowInsteadOfTrapping() {
        #expect(Pool<Int>.layout(capacity: Int.max) == nil)
        #expect(Pool<UInt8>.layout(capacity: Int.max) == nil)
        let ok = Pool<Int>.layout(capacity: 10)
        #expect(ok != nil)
        #expect(ok!.generations == 80 && ok!.occupied == 120 && ok!.freeStack == 132 && ok!.total == 172)
    }
}
