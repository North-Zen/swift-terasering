import Testing
import Terasering   // not @testable: this test sees only the public API, as a user of the package does

/// The same flow as docs/USAGE.md (safe mode, unsafe mode, pool, ownership; moving to a task is in SafeModeTests). If this stops compiling or passing, the document is wrong.
@Suite struct UsageExampleTests {
    @Test func documentedFlow() throws {
        var arena = try Arena(capacity: 4096)
        do {
            let numbers = try arena.allocate(UInt64.self, count: 4)
            let flags = try arena.allocate(UInt8.self, count: 16)
            numbers[0] = 42
            flags[15] = 1
            // Read into locals first: a closure (the right side of `&&`, or #expect) cannot capture an ArenaSpan of a
            // `var` arena (Swift 6.2 and 6.4; docs/USAGE.md).
            let first = numbers[0], last = flags[15]
            #expect(first == 42 && last == 1)
        }
        arena.reset()
        let a = try arena.allocateOffset(byteCount: 8, alignment: 8)
        #expect(a == 0)
        arena.unsafePointer(at: a).storeBytes(of: 42 as UInt64, as: UInt64.self)
        #expect(arena.unsafePointer(at: a).load(as: UInt64.self) == 42)
        let b = try arena.allocateOffset(byteCount: 16, alignment: 16)
        #expect(b == 16)
        arena.reset()
        #expect(arena.used == 0)

        var pool = try Pool<Int>(capacity: 1024)
        let h = try pool.allocate(7)
        try pool.set(h, to: 8)
        #expect(try pool.get(h) == 8)
        #expect(try pool.free(h) == 8)
        do { _ = try pool.get(h); Issue.record("expected stale") } catch { #expect(error == .stale) }

        var early = try Arena(capacity: 4096)
        _ = try early.allocateOffset(byteCount: 1, alignment: 1)
        _ = consume early
    }
}
