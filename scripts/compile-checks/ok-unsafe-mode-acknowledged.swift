// expect: compile
// strict-memory-safety
import Terasering

func run() throws {
    var arena = try Arena(capacity: 64)
    let offset = try arena.allocateOffset(byteCount: 8, alignment: 8)
    unsafe arena.unsafePointer(at: offset).storeBytes(of: 1 as UInt64, as: UInt64.self)
    var pool = try Pool<Int>(capacity: 4)
    let handle = try pool.allocate(5)
    unsafe pool.unsafeSet(at: Int(handle.index), to: 6)
}
try run()
