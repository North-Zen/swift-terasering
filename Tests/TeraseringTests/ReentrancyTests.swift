import Testing
@testable import Terasering

// Tests for the live-span counter that closes the safe-mode hole found on 2026-12-11 (docs/RESULTS.md, section 12):
// an arena stored in an actor or a global could be reset by another call during an `await` while a span was alive.

/// An arena held by an actor, the shape that had the hole.
private actor Holder {
    var arena: Arena
    init(capacity: Int) throws(ArenaError) { arena = try Arena(capacity: capacity) }

    /// Keeps a span across a suspension; returns what it reads back afterwards.
    func holdAcrossAwait(milliseconds: Int) async throws -> UInt8 {
        let span = try arena.allocate(UInt8.self, count: 8)
        span[0] = 1
        try await Task.sleep(for: .milliseconds(milliseconds))
        return span[0]
    }
    func resetAndWrite() throws {
        arena.reset()
        let other = try arena.allocate(UInt8.self, count: 8)
        other[0] = 99
    }
    func replaceArena() throws { arena = try Arena(capacity: 64) }
    var live: Int { unsafe arena.liveSpans.pointee }
    func resetOnly() { arena.reset() }
}

@Suite struct LiveSpanCounterTests {
    @Test func countsSpansAndReturnsToZero() throws {
        var a = try Arena(capacity: 64)
        do {
            let x = try a.allocate(UInt8.self, count: 4)
            var y = try a.allocateBytes(byteCount: 4, alignment: 1)
            #expect(unsafe a.liveSpans.pointee == 2)
            x[0] = 1
            var m = y.mutableSpan
            m[3] = 4
            let viaSpan = y.span[3]   // read outside #expect: its closure cannot capture a borrowed span
            #expect(y[3] == 4 && viaSpan == 4)
        }
        #expect(unsafe a.liveSpans.pointee == 0)
        a.reset()
        #expect(a.used == 0)
    }

    @Test func discardedSpanDoesNotCount() throws {
        var a = try Arena(capacity: 64)
        _ = try a.allocate(UInt64.self, count: 2)
        #expect(unsafe a.liveSpans.pointee == 0)
        a.reset()
    }

    @Test func spanEndsWhenAnErrorLeavesTheScope() throws {
        var a = try Arena(capacity: 16)
        func work(_ a: borrowing Arena) throws(ArenaError) {
            let s = try a.allocate(UInt8.self, count: 8)
            s[0] = 1
            _ = try a.allocate(UInt8.self, count: 100)   // full: throws while s is alive
        }
        #expect(throws: ArenaError.full) { try work(a) }
        #expect(unsafe a.liveSpans.pointee == 0)
        a.reset()
    }

    @Test func failedAllocationDoesNotCount() throws {
        let a = try Arena(capacity: 16)
        #expect(throws: ArenaError.full) { _ = try a.allocate(UInt8.self, count: 100) }
        #expect(throws: ArenaError.invalidArgument) { _ = try a.allocateBytes(byteCount: 0, alignment: 1) }
        #expect(unsafe a.liveSpans.pointee == 0)
    }

    @Test func actorWithoutOverlapWorks() async throws {
        let h = try Holder(capacity: 64)
        #expect(try await h.holdAcrossAwait(milliseconds: 1) == 1)
        try await h.resetAndWrite()
        #expect(await h.live == 0)
        await h.resetOnly()
    }

    @Test func optionalTakePatternWorks() throws {
        var stored: Arena? = try Arena(capacity: 64)
        var local = stored.take()!
        do {
            let s = try local.allocate(UInt8.self, count: 8)
            s[7] = 7
            #expect(s[7] == 7)
        }
        local.reset()
        stored = consume local
        let back = stored.take()
        #expect(back?.used == 0)
    }

    @Test func indexOutsideTheSpanStops() async {
        await #expect(processExitsWith: .failure) {
            let a = try Arena(capacity: 64)
            let s = try a.allocate(UInt8.self, count: 4)
            _ = s[4]
        }
        await #expect(processExitsWith: .failure) {
            let a = try Arena(capacity: 64)
            let s = try a.allocate(UInt8.self, count: 4)
            s[-1] = 0
        }
    }

    /// The hole of 2026-12-11: a reentrant call resets the arena while another call holds a span across an await.
    /// It used to read 99 (another allocation's byte); now `reset()` stops the process.
    @Test func reentrantResetStops() async {
        await #expect(processExitsWith: .failure) {
            let h = try Holder(capacity: 64)
            async let first = h.holdAcrossAwait(milliseconds: 200)
            try await Task.sleep(for: .milliseconds(50))
            try await h.resetAndWrite()
            _ = try await first
        }
    }

    /// The same, but the reentrant call replaces the arena: the old block would be freed under the live span.
    @Test func reentrantReplacementStops() async {
        await #expect(processExitsWith: .failure) {
            let h = try Holder(capacity: 64)
            async let first = h.holdAcrossAwait(milliseconds: 200)
            try await Task.sleep(for: .milliseconds(50))
            try await h.replaceArena()
            _ = try await first
        }
    }
}
