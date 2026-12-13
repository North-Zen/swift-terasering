// Measurement harness for the zero-ARC check (SPEC.md section 7, item 3). It is not part of the library.
// It runs a tight loop that uses an Arena and a Pool, and prints a checksum so the work cannot be removed.
import Terasering

/// The hot function. It is kept out of line so that its disassembly can be inspected on its own.
@inline(never)
func hot(iterations: Int, arena: inout Arena, pool: inout Pool<Int>) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<iterations {
        do {
            arena.reset()
            let a = try arena.allocateOffset(byteCount: 8, alignment: 8)
            let b = try arena.allocateOffset(byteCount: 16, alignment: 16)
            arena.unsafePointer(at: a).storeBytes(of: UInt64(truncatingIfNeeded: i), as: UInt64.self)
            arena.unsafePointer(at: b).storeBytes(of: UInt64(truncatingIfNeeded: i &* 3), as: UInt64.self)
            sum &+= arena.unsafePointer(at: a).load(as: UInt64.self) &+ arena.unsafePointer(at: b).load(as: UInt64.self)

            let h1 = try pool.allocate(i)
            let h2 = try pool.allocate(i &+ 1)
            try pool.set(h1, to: try pool.get(h2) &+ 1)
            sum &+= UInt64(truncatingIfNeeded: try pool.get(h1))
            try pool.free(h1)
            try pool.free(h2)
        } catch {
            sum &+= 1_000_000_007   // never expected; makes a failure visible in the checksum
        }
    }
    return sum
}

/// The same work through the safe mode: spans that borrow the arena, with checked indices, no offsets and no
/// raw pointers. Same checksum as `hot`.
@inline(never)
func hotSafe(iterations: Int, arena: inout Arena, pool: inout Pool<Int>) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<iterations {
        do {
            arena.reset()
            do {
                var a = try arena.allocate(UInt64.self, count: 1)
                var b = try arena.allocate(UInt64.self, count: 2)   // 16 bytes
                a[0] = UInt64(truncatingIfNeeded: i)
                b[0] = UInt64(truncatingIfNeeded: i &* 3)
                sum &+= a[0] &+ b[0]
            }

            let h1 = try pool.allocate(i)
            let h2 = try pool.allocate(i &+ 1)
            try pool.set(h1, to: try pool.get(h2) &+ 1)
            sum &+= UInt64(truncatingIfNeeded: try pool.get(h1))
            try pool.free(h1)
            try pool.free(h2)
        } catch {
            sum &+= 1_000_000_007
        }
    }
    return sum
}

/// The same work as `hotSafe` with a `ChainedArena` whose first block holds 16 bytes: the second request does not fit,
/// so it takes the chaining path in every iteration. The first iteration obtains the second block and `reset()` keeps
/// it, so the counts for 1 and 100000 iterations show that neither path allocates or reference counts per iteration.
@inline(never)
func hotChained(iterations: Int, arena: inout ChainedArena, pool: inout Pool<Int>) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<iterations {
        do {
            arena.reset()
            do {
                var a = try arena.allocate(UInt64.self, count: 1)
                var b = try arena.allocate(UInt64.self, count: 2)   // 16 bytes: in the second block
                a[0] = UInt64(truncatingIfNeeded: i)
                b[0] = UInt64(truncatingIfNeeded: i &* 3)
                sum &+= a[0] &+ b[0]
            }

            let h1 = try pool.allocate(i)
            let h2 = try pool.allocate(i &+ 1)
            try pool.set(h1, to: try pool.get(h2) &+ 1)
            sum &+= UInt64(truncatingIfNeeded: try pool.get(h1))
            try pool.free(h1)
            try pool.free(h2)
        } catch {
            sum &+= 1_000_000_007
        }
    }
    return sum
}

// Usage: HotLoop [iterations] [unsafe|safe|chained]
var iterations = 1
if CommandLine.arguments.count > 1, let n = Int(CommandLine.arguments[1]) { iterations = n }
let modeName = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "unsafe"
let safeMode = modeName == "safe"

var arena = try Arena(capacity: 256)
var pool = try Pool<Int>(capacity: 16)
if modeName == "chained" {
    var chained = try ChainedArena(blockCapacity: 16)
    let checksum = hotChained(iterations: iterations, arena: &chained, pool: &pool)
    print("mode=chained iterations=\(iterations) checksum=\(checksum) used=\(chained.used) blocks=\(chained.blockCount) count=\(pool.count)")
} else {
    let checksum = safeMode
        ? hotSafe(iterations: iterations, arena: &arena, pool: &pool)
        : hot(iterations: iterations, arena: &arena, pool: &pool)
    print("mode=\(safeMode ? "safe" : "unsafe") iterations=\(iterations) checksum=\(checksum) used=\(arena.used) count=\(pool.count)")
}
