// expect: compile
import Terasering

// Reading from a span of bytes in an optimized build. A MutableRawSpan read at the same place made the Swift 6.2.4
// optimizer crash on Linux, which is why allocateBytes returns MutableSpan<UInt8>.
func run() throws -> Int {
    let arena = try Arena(capacity: 64)
    var bytes = try arena.allocateBytes(byteCount: 8, alignment: 8)
    bytes[0] = 99
    bytes[7] = 7
    return bytes.count + Int(bytes[0]) + Int(bytes[7])
}
print(try run())
