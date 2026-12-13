// expect: compile
// strict-memory-safety
// The same program as ok-chained-spans-across-blocks.swift, built with strict memory safety and warnings as errors:
// ChainedArena in safe mode needs no `unsafe` acknowledgement.
import Terasering

private enum Light: UInt8 { case red, green }
extension Light: ArenaElement {}

func run() throws -> String {
    var arena = try ChainedArena(blockCapacity: 64, maximumBlockCapacity: 64)
    var sum = 0
    var blocks = 0
    do {
        var first = try arena.allocate(UInt64.self, count: 8)            // fills the first block
        first[0] = 7
        for i in 0..<100 {
            var s = try arena.allocate(UInt64.self, count: 2)            // 4 per block of 64 bytes
            s[1] = UInt64(i)
            sum += Int(s[1])
        }
        var lights = try arena.allocate(repeating: Light.green, count: 3)
        lights[0] = .red
        var zeros = try arena.allocateZeroed(UInt32.self, count: 2)
        sum += Int(zeros[1])
        blocks = arena.blockCount
        zeros[0] = UInt32(lights.count)
        sum += Int(first[0]) - 7                                         // adds 0 only if the first span kept its value
    }
    arena.reset()   // the spans have ended
    var reused = false
    do {
        var again = try arena.allocate(UInt64.self, count: 8)   // var: the arena is a var (docs/USAGE.md, "ArenaSpan")
        again[7] = 1
        reused = arena.blockCount == blocks
        reused = reused && again[7] == 1
    }
    return "sum=\(sum) blocks=\(blocks) reused=\(reused)"
}
print(try run())
