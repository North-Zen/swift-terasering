import Testing
import Terasering

// Safe mode of Arena (spans that borrow the arena) and unsafe mode of Pool. What the compiler refuses is checked by
// scripts/check-safety-compile.sh, because a test cannot contain code that does not compile.

extension SIMD8: FullyInhabited where Scalar == Double {}   // a user conformance, used to test alignment above 16

private func arenaError(_ body: () throws(ArenaError) -> Void) -> ArenaError? {
    do { try body(); return nil } catch { return error }
}

/// Moves an arena to the task that runs this function. `sending` makes the compiler check that nothing else keeps a reference.
private func sumInOtherTask(_ arena: consuming sending Arena) async -> Int {
    do {
        let span = try arena.allocate(Int.self, count: 4)
        for i in 0..<4 { span[i] = i + 1 }
        return span[0] + span[1] + span[2] + span[3]
    } catch { return -1 }
}

@Suite struct SafeModeTests {
    @Test func typedSpanHoldsValues() throws {
        let a = try Arena(capacity: 64)
        let s = try a.allocate(UInt32.self, count: 5)
        #expect(s.count == 5)
        for i in 0..<5 { s[i] = UInt32(i * 10) }
        #expect(s[4] == 40)
        #expect(a.used == 20)
    }

    @Test func severalSpansAreAliveAtOnce() throws {
        let a = try Arena(capacity: 64)
        let x = try a.allocate(UInt64.self, count: 2)
        let y = try a.allocate(UInt8.self, count: 3)
        let z = try a.allocateBytes(byteCount: 8, alignment: 8)
        x[0] = 11; x[1] = 22
        y[0] = 1; y[1] = 2; y[2] = 3
        z[0] = 99; z[7] = 7
        #expect(x[0] == 11 && x[1] == 22)
        #expect(y[0] == 1 && y[2] == 3)
        #expect(z.count == 8 && z[0] == 99 && z[7] == 7)
    }

    @Test func spansAreAlignedAndFollowTheCursor() throws {
        let a = try Arena(capacity: 64)
        _ = try a.allocate(UInt8.self, count: 1)
        let s = try a.allocate(UInt64.self, count: 1)
        let address = s.span.withUnsafeBufferPointer { Int(bitPattern: $0.baseAddress) }
        #expect(address % MemoryLayout<UInt64>.alignment == 0)
        #expect(a.used == 16)
    }

    @Test func failuresChangeNothing() throws {
        let a = try Arena(capacity: 16)
        _ = try a.allocate(UInt8.self, count: 4)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(UInt8.self, count: 0) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(UInt8.self, count: -1) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: 3) } == .full)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: Int.max) } == .full)   // size overflows
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: 0, alignment: 1) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: 4, alignment: 3) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: 100, alignment: 1) } == .full)
        #expect(a.used == 4)
    }

    @Test func alignmentAboveSixteenIsRejected() throws {
        let a = try Arena(capacity: 256)
        // SIMD8<Double> is 64 bytes; its alignment depends on the platform, so only assert when it is above 16.
        if MemoryLayout<SIMD8<Double>>.alignment > 16 {
            #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(SIMD8<Double>.self, count: 1) } == .invalidArgument)
            #expect(a.used == 0)
        }
    }

    @Test func resetAfterSpansEndReusesTheBlock() throws {
        var a = try Arena(capacity: 16)
        do {
            let s = try a.allocate(UInt64.self, count: 2)
            s[0] = 1; s[1] = 2
            #expect(a.used == 16)
        }
        a.reset()
        #expect(a.used == 0)
        let t = try a.allocate(UInt64.self, count: 2)
        #expect(t.count == 2)
    }

    @Test func bothModesShareTheCursor() throws {
        var a = try Arena(capacity: 64)
        let offset = try a.allocateOffset(byteCount: 8, alignment: 8)
        #expect(offset == 0)
        let s = try a.allocate(UInt8.self, count: 4)
        #expect(s.count == 4)
        let next = try a.allocateOffset(byteCount: 1, alignment: 1)
        #expect(next == 12)
    }

    @Test func arenaMovesToAnotherTask() async throws {
        let arena = try Arena(capacity: 64)
        let total = await sumInOtherTask(arena)
        #expect(total == 10)
    }

    @Test func poolUnsafeAccessMatchesCheckedAccess() throws {
        var p = try Pool<Int>(capacity: 4)
        let h = try p.allocate(7)
        #expect(p.unsafeGet(at: Int(h.index)) == 7)
        p.unsafeSet(at: Int(h.index), to: 9)
        #expect(try p.get(h) == 9)
    }
}
