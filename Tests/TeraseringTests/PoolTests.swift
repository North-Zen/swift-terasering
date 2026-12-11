import Testing
@testable import Terasering

/// Runs `body` and checks the error it throws (nil means it must not throw). The check is made here, not
/// inside `#expect`, because the macro wraps its argument in a closure that throws `any Error`, which would
/// hide the typed error.
private func expectError<T: ~Copyable>(
    _ expected: PoolError?, _ note: String = "",
    sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () throws(PoolError) -> T
) {
    var got: PoolError? = nil
    do { _ = try body() } catch { got = error }
    #expect(got == expected, Comment(rawValue: note), sourceLocation: sourceLocation)
}

private func h<E: BitwiseCopyable>(_ i: UInt32, _ g: UInt32) -> PoolHandle<E> { PoolHandle(index: i, generation: g) }

@Suite struct PoolCreationTests {
    @Test func capacityRange() {
        expectError(.invalidArgument) { () throws(PoolError) in try Pool<Int>(capacity: 0) }
        expectError(.invalidArgument) { () throws(PoolError) in try Pool<Int>(capacity: -1) }
        expectError(.invalidArgument) { () throws(PoolError) in try Pool<Int>(capacity: 4_294_967_296) }
        expectError(.invalidArgument) { () throws(PoolError) in try Pool<Int>(capacity: Int.max) }
        expectError(nil) { () throws(PoolError) in try Pool<UInt8>(capacity: 1) }
    }

    @Test func startsEmpty() throws {
        let p = try Pool<Int>(capacity: 5)
        #expect(p.count == 0)
        #expect(p.capacity == 5)
    }

    @Test func initialFreeListHasSlotZeroOnTop() throws {
        var p = try Pool<Int>(capacity: 4)
        for i in 0..<4 {
            #expect(try p.allocate(i) == h(UInt32(i), 0))
        }
    }
}

@Suite struct PoolOperationTests {
    @Test func fillsInSlotOrderThenFull() throws {
        var p = try Pool<Int>(capacity: 3)
        #expect(try p.allocate(10) == h(0, 0))
        #expect(try p.allocate(20) == h(1, 0))
        #expect(try p.allocate(30) == h(2, 0))
        expectError(.full) { () throws(PoolError) in try p.allocate(40) }
        #expect(p.count == 3)
    }

    @Test func failedAllocateChangesNothing() throws {
        var p = try Pool<Int>(capacity: 1)
        let a = try p.allocate(7)
        expectError(.full) { () throws(PoolError) in try p.allocate(8) }
        #expect(p.count == 1)
        #expect(try p.get(a) == 7)
    }

    @Test func freeBumpsGenerationAndStalesTheOldHandle() throws {
        var p = try Pool<Int>(capacity: 3)
        let a = try p.allocate(1)
        let b = try p.allocate(2)
        try p.free(a)
        let c = try p.allocate(3)
        #expect(c == h(0, 1))
        expectError(.stale) { () throws(PoolError) in try p.get(a) }
        #expect(try p.get(c) == 3)
        #expect(try p.get(b) == 2)
    }

    @Test func lastInFirstOut() throws {
        var p = try Pool<Int>(capacity: 3)
        let x = try p.allocate(1)
        let y = try p.allocate(2)
        let z = try p.allocate(3)
        try p.free(x)
        try p.free(z)
        try p.free(y)
        #expect(try p.allocate(0).index == y.index)
        #expect(try p.allocate(0).index == z.index)
        #expect(try p.allocate(0).index == x.index)
    }

    @Test func freeValidation() throws {
        var p = try Pool<Int>(capacity: 2)
        let a = try p.allocate(1)
        expectError(.invalidHandle) { () throws(PoolError) in try p.free(h(2, 0)) }
        expectError(.invalidHandle) { () throws(PoolError) in try p.free(h(UInt32.max, 0)) }
        expectError(.stale) { () throws(PoolError) in try p.free(h(1, 0)) }          // slot never allocated
        expectError(.stale) { () throws(PoolError) in try p.free(h(a.index, 5)) }    // wrong generation
        #expect(p.count == 1)
        try p.free(a)
        expectError(.stale) { () throws(PoolError) in try p.free(a) }                // double free
        #expect(p.count == 0)
    }

    @Test func invalidHandleIsReportedBeforeStale() throws {
        var p = try Pool<Int>(capacity: 2)
        expectError(.invalidHandle) { () throws(PoolError) in try p.get(h(9, 123)) }
        expectError(.invalidHandle) { () throws(PoolError) in try p.set(h(9, 123), to: 1) }
    }

    @Test func getDoesNotChangeState() throws {
        var p = try Pool<Int>(capacity: 2)
        let a = try p.allocate(4)
        for _ in 0..<3 { #expect(try p.get(a) == 4) }
        #expect(p.count == 1)
        #expect(try p.allocate(5) == h(1, 0))
    }

    @Test func setReplacesValueAndKeepsGeneration() throws {
        var p = try Pool<Int>(capacity: 2)
        let a = try p.allocate(1)
        try p.set(a, to: 99)
        #expect(try p.get(a) == 99)
        try p.free(a)
        expectError(.stale) { () throws(PoolError) in try p.set(a, to: 5) }
        expectError(.stale) { () throws(PoolError) in try p.get(a) }
    }

    @Test func countTracksOccupiedSlots() throws {
        var p = try Pool<Int>(capacity: 4)
        let a = try p.allocate(1)
        _ = try p.allocate(2)
        #expect(p.count == 2)
        try p.free(a)
        #expect(p.count == 1)
    }

    @Test func resetStalesEverythingAndRestoresInitialOrder() throws {
        var p = try Pool<Int>(capacity: 3)
        let a = try p.allocate(1)
        let b = try p.allocate(2)
        try p.free(a)          // slot 0 free (generation 1), slot 1 occupied, slot 2 never used
        p.reset()
        #expect(p.count == 0)
        expectError(.stale) { () throws(PoolError) in try p.get(b) }
        expectError(.stale) { () throws(PoolError) in try p.get(a) }
        // Free list is back to slot 0, 1, 2. Slot 0 has generation 1 (freed once), slot 1 generation 1 (reset).
        #expect(try p.allocate(0) == h(0, 1))
        #expect(try p.allocate(0) == h(1, 1))
        #expect(try p.allocate(0) == h(2, 0))
    }

    @Test func resetOnEmptyPoolKeepsGenerations() throws {
        var p = try Pool<Int>(capacity: 2)
        p.reset()
        #expect(try p.allocate(1) == h(0, 0))
    }

    @Test func generationWrapsToZero() throws {
        var p = try Pool<Int>(capacity: 1)
        p.setGenerationForTesting(slot: 0, to: UInt32.max)
        let a = try p.allocate(1)
        #expect(a == h(0, UInt32.max))
        try p.free(a)
        let b = try p.allocate(2)
        #expect(b == h(0, 0))
        expectError(.stale) { () throws(PoolError) in try p.get(a) }
    }

    @Test func generationWrapsOnReset() throws {
        var p = try Pool<Int>(capacity: 1)
        p.setGenerationForTesting(slot: 0, to: UInt32.max)
        let a = try p.allocate(1)
        p.reset()
        #expect(try p.allocate(2) == h(0, 0))
        expectError(.stale) { () throws(PoolError) in try p.get(a) }
    }

    @Test func worksForOtherTrivialElementTypes() throws {
        struct Pair: BitwiseCopyable, Equatable { var x: Int32; var y: Double }
        var p = try Pool<Pair>(capacity: 2)
        let a = try p.allocate(Pair(x: 1, y: 2.5))
        #expect(try p.get(a) == Pair(x: 1, y: 2.5))
        var q = try Pool<UInt8>(capacity: 300)
        for i in 0..<300 { _ = try q.allocate(UInt8(truncatingIfNeeded: i)) }
        #expect(try q.get(h(299, 0)) == UInt8(truncatingIfNeeded: 299))
    }

    @Test func manyCycles() throws {
        var p = try Pool<Int>(capacity: 8)
        for round in 0..<1000 {
            let a = try p.allocate(round)
            let b = try p.allocate(round + 1)
            #expect(try p.get(a) == round)
            try p.free(a)
            try p.free(b)
        }
        #expect(p.count == 0)
    }

    @Test func ownerCanBeConsumed() throws {
        for i in 1...100 {
            var p = try Pool<Int>(capacity: i)
            _ = try p.allocate(i)
            if i % 2 == 0 { _ = consume p }
        }
    }
}
