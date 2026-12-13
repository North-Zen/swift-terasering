#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
// Usage: Bench <variant> [iterations]
//
// Two scenarios, each with several variants that do the same work and must print the same checksum.
//
// Scenario "scratch": per iteration, get two small buffers (8 bytes and 16 bytes), write a value into each, read both
// back, and give everything back. Checksum per iteration: i + 3i.
// Scenario "handles": per iteration, create two values, update the first from the second, read it, remove both.
// Checksum per iteration: i + 2.
//
// A variant is only valid if the allocation it claims to do really happens on every iteration. scripts/bench-linux.sh
// checks that with the counting shim (allocation counts must grow with the iteration count for the baselines, and
// must stay constant for Terasering).
import Terasering

@inline(never) func keep(_ v: UInt64) -> UInt64 { v }   // an opaque use, so reads cannot be dropped

// MARK: scratch

@inline(never)
func scratchTerasering(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    guard var arena = try? Arena(capacity: 64) else { return 0 }
    for i in 0..<n {
        arena.reset()
        do {
            var a = try arena.allocate(UInt64.self, count: 1)
            var b = try arena.allocate(UInt64.self, count: 2)
            a[0] = UInt64(truncatingIfNeeded: i)
            b[0] = UInt64(truncatingIfNeeded: i &* 3)
            sum &+= keep(a[0]) &+ keep(b[0])
        } catch { sum &+= 1_000_000_007 }
    }
    return sum
}

/// The same work with a `ChainedArena` whose first block holds 64 bytes, as the `Arena` above: every request fits, so
/// this measures the fast path (a plain bump in the current block) against `Arena`.
@inline(never)
func scratchTeraseringChained(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    guard var arena = try? ChainedArena(blockCapacity: 64) else { return 0 }
    for i in 0..<n {
        arena.reset()
        do {
            var a = try arena.allocate(UInt64.self, count: 1)
            var b = try arena.allocate(UInt64.self, count: 2)
            a[0] = UInt64(truncatingIfNeeded: i)
            b[0] = UInt64(truncatingIfNeeded: i &* 3)
            sum &+= keep(a[0]) &+ keep(b[0])
        } catch { sum &+= 1_000_000_007 }
    }
    return sum
}

/// The same with a first block of 16 bytes: the second request does not fit and moves to the second block, which
/// the first iteration obtained and `reset()` kept. This measures the chaining path (`@inline(never)`) taken in every
/// iteration, without obtaining memory after the first.
@inline(never)
func scratchTeraseringChainedEveryIteration(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    guard var arena = try? ChainedArena(blockCapacity: 16) else { return 0 }
    for i in 0..<n {
        arena.reset()
        do {
            var a = try arena.allocate(UInt64.self, count: 1)
            var b = try arena.allocate(UInt64.self, count: 2)
            a[0] = UInt64(truncatingIfNeeded: i)
            b[0] = UInt64(truncatingIfNeeded: i &* 3)
            sum &+= keep(a[0]) &+ keep(b[0])
        } catch { sum &+= 1_000_000_007 }
    }
    return sum
}

@inline(never)
func scratchTeraseringUnsafe(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    guard var arena = try? Arena(capacity: 64) else { return 0 }
    for i in 0..<n {
        arena.reset()
        do {
            let a = try arena.allocateOffset(byteCount: 8, alignment: 8)
            let b = try arena.allocateOffset(byteCount: 16, alignment: 16)
            arena.unsafePointer(at: a).storeBytes(of: UInt64(truncatingIfNeeded: i), as: UInt64.self)
            arena.unsafePointer(at: b).storeBytes(of: UInt64(truncatingIfNeeded: i &* 3), as: UInt64.self)
            sum &+= keep(arena.unsafePointer(at: a).load(as: UInt64.self)) &+ keep(arena.unsafePointer(at: b).load(as: UInt64.self))
        } catch { sum &+= 1_000_000_007 }
    }
    return sum
}

@inline(never)
func scratchMalloc(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        let a = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        let b = UnsafeMutablePointer<UInt64>.allocate(capacity: 2)
        a.initialize(to: UInt64(truncatingIfNeeded: i))
        b.initialize(to: UInt64(truncatingIfNeeded: i &* 3))
        sum &+= keep(a.pointee) &+ keep(b.pointee)
        b.deallocate()
        a.deallocate()
    }
    return sum
}

@inline(never)
func scratchArray(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        let a = [UInt64](repeating: UInt64(truncatingIfNeeded: i), count: 1)
        let b = [UInt64](repeating: UInt64(truncatingIfNeeded: i &* 3), count: 2)
        sum &+= keep(a[0]) &+ keep(b[0])
    }
    return sum
}

/// Two arrays made once and reused: `removeAll(keepingCapacity: true)` keeps their storage, so after the first
/// iteration nothing is allocated. The first thing to try before an arena (docs/CHOOSING.md).
@inline(never)
func scratchArrayReuse(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    var a: [UInt64] = []
    var b: [UInt64] = []
    a.reserveCapacity(1)
    b.reserveCapacity(2)
    for i in 0..<n {
        a.removeAll(keepingCapacity: true)
        b.removeAll(keepingCapacity: true)
        a.append(UInt64(truncatingIfNeeded: i))
        b.append(UInt64(truncatingIfNeeded: i &* 3))
        b.append(0)
        sum &+= keep(a[0]) &+ keep(b[0])
    }
    return sum
}

/// Swift's own scoped temporary memory (SE-0524, Swift 6.4): two `withTemporaryAllocation` scopes per iteration,
/// each giving an `OutputSpan` that is released when its closure returns.
@inline(never)
func scratchTemporaryAllocation(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        withTemporaryAllocation(of: UInt64.self, capacity: 1) { a in
            a.append(UInt64(truncatingIfNeeded: i))
            withTemporaryAllocation(of: UInt64.self, capacity: 2) { b in
                b.append(UInt64(truncatingIfNeeded: i &* 3))
                b.append(0)
                sum &+= keep(a.span[0]) &+ keep(b.span[0])
            }
        }
    }
    return sum
}

final class Scratch { var a: UInt64; var b: UInt64; init(_ a: UInt64, _ b: UInt64) { self.a = a; self.b = b } }

/// Objects that do not escape the loop. The optimizer may remove them completely, so this is not a valid allocation
/// baseline. It is measured to show what the compiler does on its own.
@inline(never)
func scratchClassNonEscaping(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        let x = Scratch(UInt64(truncatingIfNeeded: i), 0)
        let y = Scratch(UInt64(truncatingIfNeeded: i &* 3), 0)
        sum &+= keep(x.a) &+ keep(y.a)
    }
    return sum
}

nonisolated(unsafe) var sinkScratch: [Scratch?] = [nil, nil]   // objects that outlive the iteration, as in a real program

@inline(never)
func scratchClassEscaping(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        let x = Scratch(UInt64(truncatingIfNeeded: i), 0)
        let y = Scratch(UInt64(truncatingIfNeeded: i &* 3), 0)
        sinkScratch[0] = x
        sinkScratch[1] = y
        sum &+= keep(x.a) &+ keep(y.a)
    }
    return sum
}

// MARK: handles

@inline(never)
func handlesPool(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    guard var pool = try? Pool<Int>(capacity: 16) else { return 0 }
    for i in 0..<n {
        do {
            let h1 = try pool.allocate(i)
            let h2 = try pool.allocate(i &+ 1)
            try pool.set(h1, to: try pool.get(h2) &+ 1)
            sum &+= keep(UInt64(truncatingIfNeeded: try pool.get(h1)))
            try pool.free(h1)
            try pool.free(h2)
        } catch { sum &+= 1_000_000_007 }
    }
    return sum
}

/// What one would write by hand: fixed arrays and a free stack. No generations, so a stale index is not detected.
struct HandWritten {
    var values = [Int](repeating: 0, count: 16)
    var free = Array((0..<16).reversed())
    mutating func allocate(_ v: Int) -> Int { let i = free.removeLast(); values[i] = v; return i }
    mutating func release(_ i: Int) { free.append(i) }
}

@inline(never)
func handlesArray(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    var pool = HandWritten()
    for i in 0..<n {
        let h1 = pool.allocate(i)
        let h2 = pool.allocate(i &+ 1)
        pool.values[h1] = pool.values[h2] &+ 1
        sum &+= keep(UInt64(truncatingIfNeeded: pool.values[h1]))
        pool.release(h1)
        pool.release(h2)
    }
    return sum
}

final class Node { var v: Int; init(_ v: Int) { self.v = v } }

@inline(never)
func handlesClassNonEscaping(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        let h1 = Node(i)
        let h2 = Node(i &+ 1)
        h1.v = h2.v &+ 1
        sum &+= keep(UInt64(truncatingIfNeeded: h1.v))
    }
    return sum
}

nonisolated(unsafe) var sinkNodes: [Node?] = [nil, nil]

@inline(never)
func handlesClassEscaping(_ n: Int) -> UInt64 {
    var sum: UInt64 = 0
    for i in 0..<n {
        let h1 = Node(i)
        let h2 = Node(i &+ 1)
        sinkNodes[0] = h1
        sinkNodes[1] = h2
        h1.v = h2.v &+ 1
        sum &+= keep(UInt64(truncatingIfNeeded: h1.v))
    }
    return sum
}

// MARK: driver

let variants: [(String, Bool, (Int) -> UInt64)] = [   // name, isScratch, function
    ("scratch-terasering-safe", true, scratchTerasering),
    ("scratch-terasering-unsafe", true, scratchTeraseringUnsafe),
    ("scratch-terasering-chained", true, scratchTeraseringChained),
    ("scratch-terasering-chained-every-iteration", true, scratchTeraseringChainedEveryIteration),
    ("scratch-malloc", true, scratchMalloc),
    ("scratch-array", true, scratchArray),
    ("scratch-array-reuse", true, scratchArrayReuse),
    ("scratch-temporary-allocation", true, scratchTemporaryAllocation),
    ("scratch-class-escaping", true, scratchClassEscaping),
    ("scratch-class-nonescaping", true, scratchClassNonEscaping),
    ("handles-terasering-pool", false, handlesPool),
    ("handles-hand-written-array", false, handlesArray),
    ("handles-class-escaping", false, handlesClassEscaping),
    ("handles-class-nonescaping", false, handlesClassNonEscaping),
]

guard CommandLine.arguments.count > 1, let variant = variants.first(where: { $0.0 == CommandLine.arguments[1] }) else {
    print("variants: " + variants.map(\.0).joined(separator: " "))
    exit(2)
}
let n = CommandLine.arguments.count > 2 ? (Int(CommandLine.arguments[2]) ?? 1) : 1
let result = variant.2(n)
let un = UInt64(n)
let expected: UInt64 = variant.1 ? 2 &* un &* (un &- 1) : un &* (un &- 1) / 2 &+ 2 &* un   // see the header
print("variant=\(variant.0) iterations=\(n) checksum=\(result) \(result == expected ? "ok" : "WRONG expected=\(expected)")")
if result != expected { exit(1) }
