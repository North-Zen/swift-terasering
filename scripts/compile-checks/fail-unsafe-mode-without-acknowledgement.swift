// expect-error: not marked with 'unsafe'
// strict-memory-safety
import Terasering

func run() throws {
    var arena = try Arena(capacity: 64)
    let offset = try arena.allocateOffset(byteCount: 8, alignment: 8)
    arena.unsafePointer(at: offset).storeBytes(of: 1 as UInt64, as: UInt64.self)   // rejected: needs `unsafe`
}
try run()
