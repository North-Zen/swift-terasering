// expect: compile
// KNOWN HOLE in Swift itself (swiftlang/swift#95425), the same as known-hole-borrowed-arena-replaced-across-await.swift, with a Pool: the
// actor's stored pool is borrowed by an async function, a reentrant call replaces it, and the borrower's `get` reads
// freed memory. Only built, not run.
import Terasering

actor Holder {
    var pool = try! Pool<UInt64>(capacity: 4)
    func work(_ p: borrowing Pool<UInt64>, _ h: Pool<UInt64>.Handle) async throws -> UInt64 {
        try await Task.sleep(for: .milliseconds(100))
        return try p.get(h)                 // the old block may be freed here
    }
    func entry(_ h: Pool<UInt64>.Handle) async throws -> UInt64 { try await work(pool, h) }
    func replace() throws { pool = try Pool<UInt64>(capacity: 4) }
}
