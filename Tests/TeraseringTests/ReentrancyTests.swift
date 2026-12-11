import Testing
@testable import Terasering
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The signal a failed `precondition` raises in an optimized or debug build: a trap instruction.
#if arch(x86_64) || arch(i386)
private let trapSignal = SIGILL
#else
private let trapSignal = SIGTRAP
#endif

// Tests for the live-span counter that closes the safe-mode hole found on 2026-12-11 (docs/RESULTS.md, section 12):
// an arena stored in an actor or a global could be reset by another call during an `await` while a span was alive.

/// An arena held by an actor, the shape that had the hole.
private actor Holder {
    var arena: Arena
    init(capacity: Int) throws(ArenaError) { arena = try Arena(capacity: capacity) }

    /// Keeps a span across a suspension: allocates, says so through `started`, then waits until `gate` yields.
    /// Returns what the span reads back afterwards. No sleeps, so the order does not depend on timing.
    func holdAcrossAwait(started: AsyncStream<Void>.Continuation, gate: AsyncStream<Void>) async throws -> UInt8 {
        var span = try arena.allocate(UInt8.self, count: 8)
        span[0] = 1
        started.yield()
        for await _ in gate { break }
        return span[0]
    }
    func resetAndWrite() throws {
        arena.reset()
        var other = try arena.allocate(UInt8.self, count: 8)
        other[0] = 99
    }
    func replaceArena() throws { arena = try Arena(capacity: 64) }
    var live: Int { arena.liveSpanCount }
    func resetOnly() { arena.reset() }
}

// The pattern from docs/USAGE.md ("Where the arena lives"), copied word for word apart from `hasArena`.
enum EncoderError: Error { case busy, arena(ArenaError) }

actor Encoder {
    var arena: Arena? = try! Arena(capacity: 4096)

    func encode(count: Int) async throws(EncoderError) -> UInt8 {
        guard var local = arena.take() else { throw .busy }   // another call has it out
        var result: UInt8 = 0
        var failure: ArenaError? = nil
        do throws(ArenaError) {
            var span = try local.allocate(UInt8.self, count: count)
            span[0] = 7
            await Task.yield()             // a suspension: other calls may run, none can reach `local`
            result = span[0]
        } catch { failure = error }
        local.reset()
        arena = consume local              // put back, also after an error
        if let failure { throw .arena(failure) }
        return result
    }

    var hasArena: Bool { arena != nil }
}

@Suite struct LiveSpanCounterTests {
    @Test func countsSpansAndReturnsToZero() throws {
        var a = try Arena(capacity: 64)
        do {
            var x = try a.allocate(UInt8.self, count: 4)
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
            var s = try a.allocate(UInt8.self, count: 8)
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
        let (startedStream, started) = AsyncStream<Void>.makeStream()
        let (gate, open) = AsyncStream<Void>.makeStream()
        async let first = h.holdAcrossAwait(started: started, gate: gate)
        for await _ in startedStream { break }
        #expect(await h.live == 1)
        open.yield()
        #expect(try await first == 1)
        try await h.resetAndWrite()
        #expect(await h.live == 0)
        await h.resetOnly()
    }

    @Test func takeOutPatternFromUsage() async throws {
        let e = Encoder()
        #expect(try await e.encode(count: 8) == 7)
        do { _ = try await e.encode(count: 10_000); Issue.record("expected an error") }
        catch EncoderError.arena(let error) { #expect(error == .full) }
        catch { Issue.record("unexpected \(error)") }
        #expect(try await e.encode(count: 8) == 7)   // the arena was put back after the error
        #expect(await e.hasArena)
    }

    @Test func indexOutsideTheSpanStops() async {
        await #expect(processExitsWith: .signal(trapSignal)) {
            let a = try! Arena(capacity: 64)
            var s = try! a.allocate(UInt8.self, count: 4)
            _ = s[4]
        }
        await #expect(processExitsWith: .signal(trapSignal)) {
            let a = try! Arena(capacity: 64)
            var s = try! a.allocate(UInt8.self, count: 4)
            s[-1] = 0
        }
    }

    /// The hole of 2026-12-11: a reentrant call resets the arena while another call holds a span across an await.
    /// It used to read 99 (another allocation's byte); now `reset()` stops the process.
    @Test func reentrantResetStops() async {
        await #expect(processExitsWith: .signal(trapSignal)) {
            let h = try! Holder(capacity: 64)
            let (startedStream, started) = AsyncStream<Void>.makeStream()
            let (gate, open) = AsyncStream<Void>.makeStream()
            async let first = h.holdAcrossAwait(started: started, gate: gate)
            for await _ in startedStream { break }
            try! await h.resetAndWrite()   // must trap here: a span from the arena is alive in the other call
            open.yield()
            _ = try? await first
        }
    }

    /// The same, but the reentrant call replaces the arena: the old block would be freed under the live span.
    @Test func reentrantReplacementStops() async {
        await #expect(processExitsWith: .signal(trapSignal)) {
            let h = try! Holder(capacity: 64)
            let (startedStream, started) = AsyncStream<Void>.makeStream()
            let (gate, open) = AsyncStream<Void>.makeStream()
            async let first = h.holdAcrossAwait(started: started, gate: gate)
            for await _ in startedStream { break }
            try! await h.replaceArena()   // must trap here: a span from the arena is alive in the other call
            open.yield()
            _ = try? await first
        }
    }
}
