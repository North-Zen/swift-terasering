import Testing
import Terasering

// ChainedArena: an arena that grows by chaining blocks (outside the specification). What the compiler refuses, and
// the traps, are checked by scripts/check-safety-compile.sh (the chained-* snippets).

private enum Light: UInt8 { case red, amber, green }
extension Light: ArenaElement {}

private func chainedError(_ body: () throws(ArenaError) -> Void) -> ArenaError? {
    do { try body(); return nil } catch { return error }
}

private func address<T>(_ span: borrowing ArenaValues<T>) -> Int {
    span.span.withUnsafeBufferPointer { Int(bitPattern: $0.baseAddress) }
}

/// The state that a failed call must leave unchanged.
private func state(_ a: borrowing ChainedArena) -> [Int] {
    [a.used, a.capacity, a.blockCount, a.liveSpanCount]
}

@Suite struct ChainedArenaTests {
    @Test func creationChecksItsArguments() {
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: 0) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: -1) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: 64, maximumBlockCapacity: 32) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: 64, maximumCapacity: 63) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: Int.max) } == .outOfMemory)
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: Int.max / 2) } == .outOfMemory)
        #expect(chainedError { () throws(ArenaError) in _ = try ChainedArena(blockCapacity: 64, maximumBlockCapacity: 64, maximumCapacity: 64) } == nil)
    }

    @Test func bumpsInTheFirstBlock() throws {
        let a = try ChainedArena(blockCapacity: 64)
        #expect(a.used == 0 && a.capacity == 64 && a.blockCount == 1 && a.liveSpanCount == 0)
        let x = try a.allocate(UInt8.self, count: 3)
        let y = try a.allocate(UInt64.self, count: 2)   // aligned to 8: starts at 8
        #expect(a.used == 24 && a.blockCount == 1 && a.liveSpanCount == 2)
        #expect(address(y) - address(x) == 8)
        #expect(address(y) % 8 == 0 && address(x) % 16 == 0)
    }

    @Test func spansStayValidAcrossABlockBoundary() throws {
        let a = try ChainedArena(blockCapacity: 64)
        var first = try a.allocate(UInt64.self, count: 6)   // 48 bytes of 64
        for i in first.indices { first[i] = UInt64(i) &* 1000 }
        var second = try a.allocate(UInt64.self, count: 4)  // 32 bytes: does not fit, chains a block of 128
        #expect(a.blockCount == 2 && a.capacity == 64 + 128)
        #expect(a.used == 48 + 32)
        for i in second.indices { second[i] = UInt64(i) &+ 7 }
        var ok = true
        for i in first.indices { ok = ok && first[i] == UInt64(i) &* 1000 }
        for i in second.indices { ok = ok && second[i] == UInt64(i) &+ 7 }
        #expect(ok)
        let lo = address(first), hi = address(second)
        #expect(hi + 32 <= lo || lo + 48 <= hi)   // no overlap
        #expect(hi % 16 == 0)
        #expect(a.liveSpanCount == 2)
    }

    @Test func manyBlocksKeepEveryValue() throws {
        // Fixed size blocks of 64 bytes; 40 bytes per request, so every request needs a new block.
        let a = try ChainedArena(blockCapacity: 64, maximumBlockCapacity: 64)
        var anchor = try a.allocate(UInt32.self, count: 10)
        for i in anchor.indices { anchor[i] = UInt32(i) &+ 0xABC0 }
        var seen = Set<Int>()
        var sum: UInt64 = 0
        for n in 0..<1000 {
            var s = try a.allocate(UInt64.self, count: 5)
            for i in s.indices { s[i] = UInt64(n &* 5 &+ i) }
            for i in s.indices { sum &+= s[i] }
            seen.insert(address(s) / 64)
        }
        #expect(a.blockCount == 1001)
        #expect(a.capacity == 1001 * 64)
        #expect(a.used == 1001 * 40)
        #expect(sum == UInt64(4999 * 5000 / 2))
        #expect(seen.count == 1000)
        var ok = true
        for i in anchor.indices { ok = ok && anchor[i] == UInt32(i) &+ 0xABC0 }
        #expect(ok)
    }

    @Test func blockSizesDoubleUpToTheCap() throws {
        let a = try ChainedArena(blockCapacity: 64, maximumBlockCapacity: 256)
        var capacities: [Int] = []
        for _ in 0..<5 {
            _ = try a.allocateBytes(byteCount: 64, alignment: 1)   // fills a block of 64, then needs another
            capacities.append(a.capacity)
        }
        // Blocks: 64, 128 (holds 2 requests), 256 (holds 4).
        #expect(capacities == [64, 64 + 128, 64 + 128, 64 + 128 + 256, 64 + 128 + 256])
        for _ in 0..<2 { _ = try a.allocateBytes(byteCount: 64, alignment: 1) }   // fill the block of 256
        let before = a.capacity
        _ = try a.allocateBytes(byteCount: 64, alignment: 1)
        #expect(a.capacity - before == 256)   // capped
    }

    @Test func aLargeRequestGetsABlockOfItsOwnSize() throws {
        let a = try ChainedArena(blockCapacity: 64, maximumBlockCapacity: 64)
        var big = try a.allocate(UInt8.self, count: 10_000)
        #expect(a.blockCount == 2 && a.capacity == 64 + 10_000)
        big[9_999] = 9
        #expect(big[9_999] == 9)
        _ = try a.allocate(UInt8.self, count: 1)   // the large block is full: a block of 64 follows
        #expect(a.blockCount == 3 && a.capacity == 64 + 10_000 + 64)
    }

    @Test func theTotalLimitGivesFullAndChangesNothing() throws {
        let a = try ChainedArena(blockCapacity: 64, maximumCapacity: 100)
        _ = try a.allocate(UInt8.self, count: 64)
        let small = try a.allocate(UInt8.self, count: 30)   // the next block is cut to the 36 bytes left
        #expect(a.capacity == 100 && a.blockCount == 2)
        let before = state(a)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocate(UInt8.self, count: 7) } == .full)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocate(repeating: true, count: 7) } == .full)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocateZeroed(UInt8.self, count: 7) } == .full)
        #expect(state(a) == before)
        _ = try a.allocate(UInt8.self, count: 6)   // still fits in the cut block
        #expect(a.used == 100)
        _ = small.count
    }

    @Test func failedCallsChangeNothing() throws {
        let a = try ChainedArena(blockCapacity: 64)
        _ = try a.allocate(UInt8.self, count: 5)
        let before = state(a)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: 0) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: -3) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: 0, alignment: 8) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: 8, alignment: 32) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: 8, alignment: 3) } == .invalidArgument)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: Int.max) } == .full)        // size overflows
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: Int.max, alignment: 1) } == .outOfMemory)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocateBytes(byteCount: Int.max / 2, alignment: 1) } == .outOfMemory)
        #expect(chainedError { () throws(ArenaError) in _ = try a.allocate(repeating: Light.red, count: Int.max / 4) } == .outOfMemory)
        #expect(state(a) == before)
        let next = try a.allocate(UInt8.self, count: 1)
        #expect(a.used == 6 && a.blockCount == 1)
        _ = next.count
    }

    @Test func resetKeepsTheBlocksAndUsesThemAgain() throws {
        var a = try ChainedArena(blockCapacity: 64)
        for _ in 0..<3 {
            do {
                let x = try a.allocate(UInt8.self, count: 60)
                let y = try a.allocate(UInt8.self, count: 100)   // block 2 (128)
                let z = try a.allocate(UInt8.self, count: 200)   // block 3 (256)
                _ = x.count + y.count + z.count
            }
            #expect(a.blockCount == 3 && a.capacity == 64 + 128 + 256)
            #expect(a.used == 360)
            a.reset()
            #expect(a.used == 0 && a.blockCount == 3)
        }
        // A request that fits none of the kept blocks after the first gets a new one at the end of the chain.
        _ = try a.allocate(UInt8.self, count: 64)
        _ = try a.allocate(UInt8.self, count: 300)
        #expect(a.blockCount == 4 && a.capacity == 64 + 128 + 256 + 512)
        a.reset(keepingCapacity: false)
        #expect(a.used == 0 && a.blockCount == 1 && a.capacity == 64)
        _ = try a.allocate(UInt8.self, count: 64)
        _ = try a.allocate(UInt8.self, count: 1)
        #expect(a.capacity == 64 + 128)   // the doubling started again
    }

    @Test func initializedAllocationAcrossBlocks() throws {
        var a = try ChainedArena(blockCapacity: 32, maximumBlockCapacity: 32)
        do {
            var dirty = try a.allocate(UInt8.self, count: 32)
            for i in dirty.indices { dirty[i] = 5 }
            var dirty2 = try a.allocate(UInt8.self, count: 32)
            for i in dirty2.indices { dirty2[i] = 0xAB }
        }
        a.reset()
        var lights = try a.allocate(repeating: Light.green, count: 32)
        var flags = try a.allocate(repeating: false, count: 32)   // the second, dirty block
        var zeros = try a.allocateZeroed(UInt64.self, count: 3)   // var: the arena is a var
        var ok = true
        for i in lights.indices { ok = ok && lights[i] == .green }
        for i in flags.indices { ok = ok && !flags[i] }
        for i in zeros.indices { ok = ok && zeros[i] == 0 }
        #expect(ok)
        flags[1] = true
        #expect(flags[1] && !flags[0])
        #expect(a.blockCount == 3 && a.liveSpanCount == 3)
    }

    @Test func spansAreCountedAndEnd() throws {
        var a = try ChainedArena(blockCapacity: 16)
        do {
            let x = try a.allocate(UInt64.self, count: 2)
            #expect(a.liveSpanCount == 1)
            do {
                let y = try a.allocate(UInt64.self, count: 8)   // in a new block
                #expect(a.liveSpanCount == 2)
                _ = y.count
            }
            #expect(a.liveSpanCount == 1)
            _ = x.count
        }
        #expect(a.liveSpanCount == 0)
        a.reset()
    }

    @Test func movedArenaKeepsItsState() throws {
        let a = try ChainedArena(blockCapacity: 16)
        try fill(a)   // spans made in a callee: this function can then move the arena
        let b = a   // a move: the header and blocks go with it
        #expect(b.blockCount == 2 && b.used == 24)
        var c = b
        c.reset(keepingCapacity: false)
        #expect(c.blockCount == 1 && c.used == 0)
    }

    @Test func standardSpanViews() throws {
        let a = try ChainedArena(blockCapacity: 8)
        var s = try a.allocate(Int32.self, count: 4)   // does not fit in 8: a new block
        var m = s.mutableSpan
        for i in m.indices { m[i] = Int32(i) * 2 }
        #expect(s.span[3] == 6)
    }
}

/// Allocates 24 bytes from `a` (which then needs a second block if its first holds 16).
private func fill(_ a: borrowing ChainedArena) throws {
    let s = try a.allocate(UInt64.self, count: 3)
    _ = s.count
}
