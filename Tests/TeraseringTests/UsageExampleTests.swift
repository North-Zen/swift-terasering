import Testing
import Terasering   // not @testable: this test sees only the public API, as a user of the package does

/// The same flow as docs/USAGE.md. If this stops compiling or passing, the document is wrong.
@Suite struct UsageExampleTests {
    @Test func documentedFlow() throws {
        var arena = try Arena(capacity: 4096)
        let a = try arena.alloc(size: 8, align: 8)
        #expect(a == 0)
        arena.pointer(at: a).storeBytes(of: 42 as UInt64, as: UInt64.self)
        #expect(arena.pointer(at: a).load(as: UInt64.self) == 42)
        let b = try arena.alloc(size: 16, align: 16)
        #expect(b == 16)
        arena.reset()
        #expect(arena.used == 0)

        var pool = try Pool<Int>(capacity: 1024)
        let h = try pool.allocate(7)
        try pool.set(h, 8)
        #expect(try pool.get(h) == 8)
        try pool.free(h)
        do { _ = try pool.get(h); Issue.record("expected stale") } catch { #expect(error == .stale) }

        var early = try Arena(capacity: 4096)
        _ = try early.alloc(size: 1, align: 1)
        _ = consume early
    }
}
