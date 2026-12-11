import Testing
@testable import Terasering

/// Runs `body` and checks the error it throws (nil means it must not throw). The check is made here, not
/// inside `#expect`, because the macro wraps its argument in a closure that throws `any Error`, which would
/// hide the typed error.
private func expectError<T: ~Copyable>(
    _ expected: ArenaError?, _ note: String = "",
    sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () throws(ArenaError) -> T
) {
    var got: ArenaError? = nil
    do { _ = try body() } catch { got = error }
    #expect(got == expected, Comment(rawValue: note), sourceLocation: sourceLocation)
}

@Suite struct ArenaCreationTests {
    @Test func capacityMustBePositive() {
        expectError(.invalidArgument) { () throws(ArenaError) in try Arena(capacity: 0) }
        expectError(.invalidArgument) { () throws(ArenaError) in try Arena(capacity: -1) }
        expectError(.invalidArgument) { () throws(ArenaError) in try Arena(capacity: Int.min) }
    }

    @Test func unobtainableBlockIsOutOfMemory() {
        expectError(.outOfMemory) { () throws(ArenaError) in try Arena(capacity: Int.max) }
    }

    @Test func initialStateIsEmpty() throws {
        let a = try Arena(capacity: 64)
        #expect(a.used == 0)
        #expect(a.capacity == 64)
    }

    @Test func blockStartIsAlignedTo16() throws {
        for _ in 0..<100 {
            let a = try Arena(capacity: 1)
            #expect(Int(bitPattern: a.unsafePointer(at: 0)) % 16 == 0)
        }
    }
}

@Suite struct ArenaAllocTests {
    @Test func sizeMustBePositive() throws {
        var a = try Arena(capacity: 64)
        expectError(.invalidArgument) { () throws(ArenaError) in try a.allocateOffset(byteCount: 0, alignment: 1) }
        expectError(.invalidArgument) { () throws(ArenaError) in try a.allocateOffset(byteCount: -4, alignment: 1) }
        #expect(a.used == 0)
    }

    @Test func alignMustBePowerOfTwoUpTo16() throws {
        var a = try Arena(capacity: 1024)
        for bad in [0, -1, 3, 5, 6, 7, 9, 12, 24, 32, 64] {
            expectError(.invalidArgument, "align \(bad)") { () throws(ArenaError) in try a.allocateOffset(byteCount: 1, alignment: bad) }
        }
        for good in [1, 2, 4, 8, 16] {
            expectError(nil, "align \(good)") { () throws(ArenaError) in try a.allocateOffset(byteCount: 1, alignment: good) }
        }
    }

    @Test func sizeIsCheckedBeforeAlign() throws {
        // Both are invalid. The specification fixes the order of checks, but both give the same error,
        // so the observable rule is that neither one may succeed and neither may change state.
        var a = try Arena(capacity: 64)
        expectError(.invalidArgument) { () throws(ArenaError) in try a.allocateOffset(byteCount: 0, alignment: 3) }
        #expect(a.used == 0)
        // An invalid argument is reported even when the arena is also full.
        _ = try a.allocateOffset(byteCount: 64, alignment: 1)
        expectError(.invalidArgument) { () throws(ArenaError) in try a.allocateOffset(byteCount: 0, alignment: 1) }
        expectError(.invalidArgument) { () throws(ArenaError) in try a.allocateOffset(byteCount: 1, alignment: 3) }
    }

    @Test func offsetsArePaddedToAlignment() throws {
        var a = try Arena(capacity: 64)
        #expect(try a.allocateOffset(byteCount: 1, alignment: 1) == 0)
        #expect(try a.allocateOffset(byteCount: 8, alignment: 8) == 8)
        #expect(try a.allocateOffset(byteCount: 4, alignment: 4) == 16)
        #expect(a.used == 20)
    }

    @Test func returnedAddressesAreAligned() throws {
        var a = try Arena(capacity: 4096)
        for align in [1, 2, 4, 8, 16, 1, 16, 2, 8] {
            let off = try a.allocateOffset(byteCount: 3, alignment: align)
            #expect(off % align == 0)
            #expect(Int(bitPattern: a.unsafePointer(at: off)) % align == 0)
        }
    }

    @Test func exactFillThenFull() throws {
        var a = try Arena(capacity: 16)
        #expect(try a.allocateOffset(byteCount: 16, alignment: 1) == 0)
        expectError(.full) { () throws(ArenaError) in try a.allocateOffset(byteCount: 1, alignment: 1) }
        #expect(a.used == 16)
    }

    @Test func failedAllocationLeavesUsedUnchanged() throws {
        var a = try Arena(capacity: 16)
        _ = try a.allocateOffset(byteCount: 10, alignment: 1)
        expectError(.full) { () throws(ArenaError) in try a.allocateOffset(byteCount: 8, alignment: 1) }
        #expect(a.used == 10)
        #expect(try a.allocateOffset(byteCount: 6, alignment: 1) == 10)
    }

    @Test func paddingCanMakeAnAllocationNotFit() throws {
        var a = try Arena(capacity: 16)
        _ = try a.allocateOffset(byteCount: 1, alignment: 1)
        expectError(.full) { () throws(ArenaError) in try a.allocateOffset(byteCount: 8, alignment: 16) }
        #expect(a.used == 1)
    }

    @Test func arithmeticOverflowIsFull() throws {
        var a = try Arena(capacity: 64)
        _ = try a.allocateOffset(byteCount: 3, alignment: 1)
        expectError(.full) { () throws(ArenaError) in try a.allocateOffset(byteCount: Int.max, alignment: 1) }
        expectError(.full) { () throws(ArenaError) in try a.allocateOffset(byteCount: Int.max - 2, alignment: 16) }
        #expect(a.used == 3)
    }

    @Test func allocationsDoNotOverlap() throws {
        var a = try Arena(capacity: 1000)
        var ranges: [Range<Int>] = []
        let plan: [(Int, Int)] = [(3, 1), (8, 8), (5, 2), (16, 16), (1, 4), (7, 8)]
        for (size, align) in plan {
            let off = try a.allocateOffset(byteCount: size, alignment: align)
            ranges.append(off..<(off + size))
        }
        for i in ranges.indices {
            for j in ranges.indices where i < j {
                #expect(!ranges[i].overlaps(ranges[j]))
            }
        }
    }

    @Test func memoryIsUsableAndKeepsItsContents() throws {
        var a = try Arena(capacity: 64)
        let x = try a.allocateOffset(byteCount: 8, alignment: 8)
        let y = try a.allocateOffset(byteCount: 8, alignment: 8)
        a.unsafePointer(at: x).storeBytes(of: 0x1111_2222_3333_4444 as UInt64, as: UInt64.self)
        a.unsafePointer(at: y).storeBytes(of: 0x5555_6666_7777_8888 as UInt64, as: UInt64.self)
        #expect(a.unsafePointer(at: x).load(as: UInt64.self) == 0x1111_2222_3333_4444)
        #expect(a.unsafePointer(at: y).load(as: UInt64.self) == 0x5555_6666_7777_8888)
    }
}

@Suite struct ArenaResetAndReleaseTests {
    @Test func resetRewindsAndKeepsCapacity() throws {
        var a = try Arena(capacity: 32)
        _ = try a.allocateOffset(byteCount: 32, alignment: 1)
        a.reset()
        #expect(a.used == 0)
        #expect(a.capacity == 32)
        #expect(try a.allocateOffset(byteCount: 32, alignment: 1) == 0)
    }

    @Test func resetOnEmptyArenaIsHarmless() throws {
        var a = try Arena(capacity: 8)
        a.reset()
        a.reset()
        #expect(a.used == 0)
    }

    @Test func resetAfterFailureWorks() throws {
        var a = try Arena(capacity: 4)
        expectError(.full) { () throws(ArenaError) in try a.allocateOffset(byteCount: 5, alignment: 1) }
        a.reset()
        #expect(try a.allocateOffset(byteCount: 4, alignment: 1) == 0)
    }

    @Test func ownerCanBeConsumed() throws {
        // Using `a` after `consume` does not compile, which is the compile time rule of section 3.5.
        // Here we only check that releasing many blocks, early and at scope end, does not fail.
        for i in 1...200 {
            var a = try Arena(capacity: i * 100)
            _ = try a.allocateOffset(byteCount: i, alignment: 1)
            if i % 2 == 0 { _ = consume a }
        }
    }
}
