// expect: compile
import Terasering

// The 0.2.0 names still compile in 0.3.0 (with deprecation warnings).
struct Pair { var a: UInt32; var b: UInt32 }
extension Pair: AnyBitPattern {}

func run() throws -> Int {
    var arena = try Arena(capacity: 64)
    let offset = try arena.alloc(size: 8, align: 8)
    do { _ = try arena.allocateBytes(size: 4, align: 4) }
    var pool = try Pool<Int>(capacity: 2)
    let h: PoolHandle<Int> = try pool.allocate(1)
    try pool.set(h, 2)
    return offset + (try pool.get(h)) + (unsafe pool.unsafeGet(index: 0))
}
print(try run())
