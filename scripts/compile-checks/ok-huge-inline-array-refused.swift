// expect: compile
// run-output: huge refused, wrapped refused, small 4 values sum 10
// The current Swift compiler (6.2.4 and 6.4.3) computes the size of an InlineArray of 4 GiB or more modulo 2^32:
// MemoryLayout<InlineArray<536870912, UInt64>>.size is 0 and InlineArray<2305843009213693953, UInt64> has size 8,
// while the subscript still accepts every index up to the full count. Before 0.5.0 a user conformance made the arena
// hand out a region that small (AddressSanitizer: heap-buffer-overflow). The library now provides the conformance
// and checks the size, so allocate throws invalidArgument. A normal InlineArray still works.
import Terasering

func refused<T: FullyInhabited>(_ type: T.Type) -> Bool {
    do {
        let arena = try Arena(capacity: 64)
        _ = try arena.allocate(type, count: 1)
        return false
    } catch .invalidArgument { return true } catch { return false }
}

if #available(macOS 26, *) {
    let huge = refused(InlineArray<2305843009213693953, UInt64>.self)
    let wrapped = refused(InlineArray<536870912, UInt64>.self)
    var arena = try Arena(capacity: 64)
    var sum: UInt32 = 0
    do {
        var span = try arena.allocate(InlineArray<4, UInt32>.self, count: 2)
        span[1] = [1, 2, 3, 4]
        let row = span[1]
        for i in row.indices { sum += row[i] }
    }
    arena.reset()
    print("\(huge ? "huge refused" : "huge ACCEPTED"), \(wrapped ? "wrapped refused" : "wrapped ACCEPTED"), small 4 values sum \(sum)")
}
