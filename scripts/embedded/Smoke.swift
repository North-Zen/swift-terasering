// Smoke program for Terasering in Embedded Swift (no Swift Testing, no Foundation). Built and run by
// scripts/check-embedded.sh, which compiles it for every target and runs it where it can (the host, wasm32).
// It covers Arena (its own block and caller memory), Pool (the same), ChainedArena and initialized allocation.
// ArenaBank is not in an Embedded build (Sources/Terasering/ArenaBank.swift says why).
//
// A normal build runs every check and prints "embedded smoke ok" as its last line. A build with one of the
// conditions below runs the checks, prints "trap expected next", and then does something the library must stop
// with a trap; the script expects a trap and no line after that one:
//   SMOKE_TRAP_INDEX         an index past the end of an ArenaSpan
//   SMOKE_TRAP_RESET         Arena.reset() through a global while a span from it is alive
//   SMOKE_TRAP_CHAINED_RESET ChainedArena.reset() through a global while a span from it is alive
import Terasering

struct Point: FullyInhabited { var x: Int32; var y: Int32 }
enum Direction: ArenaElement { case north, east, south, west }

func check(_ ok: Bool, _ what: StaticString) {
    if !ok { print("FAIL", terminator: " "); print(what); _ = fflush(nil); fatalError() }
}

/// Output to a pipe is buffered and a trap ends the program without writing the buffer, so a trap build flushes the
/// line it prints before the trap. (wasm-support.c provides a `fflush` that does nothing: output there is unbuffered.)
@_extern(c, "fflush") func fflush(_ stream: OpaquePointer?) -> CInt

func announceTrap() {
    print("trap expected next")
    _ = fflush(nil)
}

/// Keeps a value unknown to the optimizer, so that a check is done at run time.
@inline(never) func opaque(_ n: Int) -> Int { n }

func arenaOwned() throws(ArenaError) {
    var arena = try Arena(capacity: 256)
    do {
        var points = try arena.allocate(Point.self, count: 4)
        for i in points.indices { points[i] = Point(x: Int32(i), y: Int32(i * 2)) }
        check(points[3].y == 6, "span write and read")
        check(arena.liveSpanCount == 1, "live span counted")
    }
    check(arena.liveSpanCount == 0, "live span released")
    let offset = try arena.allocateOffset(byteCount: 8, alignment: 8)
    check(offset % 8 == 0, "offset aligned")
    do {
        _ = try arena.allocateOffset(byteCount: 4096, alignment: 1)
        check(false, "full not reported")
    } catch {
        check(error == .full, "full reported")
    }
    arena.reset()
    check(arena.used == 0, "reset")
}

/// Initialized allocation: values with invalid bit patterns (Bool, an enum, an optional), and zeroed memory.
func initializedAllocation() throws(ArenaError) {
    let arena = try Arena(capacity: 256)
    let flags = try arena.allocate(repeating: true, count: 5)
    check(flags[4], "repeating Bool")
    let directions = try arena.allocate(repeating: Direction.south, count: 3)
    check(directions[2] == .south, "repeating enum")
    let maybe = try arena.allocate(repeating: Optional<UInt16>.none, count: 2)
    check(maybe[1] == nil, "repeating optional")
    let zeros = try arena.allocateZeroed(UInt64.self, count: 4)
    check(zeros[0] == 0 && zeros[3] == 0, "zeroed")
    check(arena.liveSpanCount == 4, "four spans alive")
}

/// Arenas over caller memory: the library obtains nothing. The region is a local `InlineArray`, used at an aligned
/// start and at a start one byte later, so that the alignment padding is used. It is filled with 0xAB first, so that a
/// header byte the arena does not set is seen (where `Int` is 4 bytes, the header is four of them).
func arenaRegion() throws(ArenaError) {
    var storage = InlineArray<160, UInt8>(repeating: 0xAB)
    var bytes = storage.mutableSpan
    try bytes.withUnsafeMutableBytes { (region: UnsafeMutableRawBufferPointer) throws(ArenaError) in
        for skip in 0..<2 {
            let part = unsafe UnsafeMutableRawBufferPointer(rebasing: region[skip...])
            var arena = try unsafe Arena(region: part)
            check(arena.capacity > 0 && arena.capacity <= part.count - 16, "region capacity")
            do {
                var words = try arena.allocate(UInt32.self, count: 8)
                words[7] = 0xCAFE
                check(words[7] == 0xCAFE, "region span")
                let start = words.span.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) }
                check(start % 16 == 0, "region data aligned to 16")
            }
            arena.reset()
            check(arena.used == 0, "region reset")
        }
        do throws(ArenaError) {
            _ = try unsafe Arena(region: UnsafeMutableRawBufferPointer(rebasing: region[0..<16]))
            check(false, "region too small not reported")
        } catch {
            check(error == .invalidArgument, "region too small")
        }
    }
}

func pool() throws(PoolError) {
    var pool = try Pool<UInt16>(capacity: 4)
    let a = try pool.allocate(7)
    let b = try pool.allocate(9)
    check(try pool.get(b) == 9, "pool get")
    try pool.free(a)
    do {
        _ = try pool.get(a)
        check(false, "stale not reported")
    } catch {
        check(error == .stale, "stale reported")
    }
    let c = try pool.allocate(11)
    check(c.index == a.index && c.generation == a.generation &+ 1, "slot reused with new generation")
    pool.reset()
    check(pool.count == 0, "pool reset")
}

func poolRegion() throws(PoolError) {
    guard let needed = Pool<UInt64>.regionByteCount(capacity: 6) else { check(false, "region size"); return }
    var storage = InlineArray<128, UInt8>(repeating: 0xAB)
    check(needed <= 127, "region size fits the storage")
    var bytes = storage.mutableSpan
    try bytes.withUnsafeMutableBytes { (region: UnsafeMutableRawBufferPointer) throws(PoolError) in
        var pool = try unsafe Pool<UInt64>(capacity: 6, region: UnsafeMutableRawBufferPointer(rebasing: region[1...]))
        var handles = InlineArray<6, PoolHandle<UInt64>>(repeating: PoolHandle(index: 0, generation: 0))
        for i in 0..<6 { handles[i] = try pool.allocate(UInt64(i + 1) &* 0x0101_0101_0101) }
        check(try pool.get(handles[5]) == 6 &* 0x0101_0101_0101, "region pool get")
        // Slot 0 (the first value) must sit at the first address aligned to 16 from region[1], and the padding bytes
        // before it must be untouched. (A test may look; a program must not touch the region while the pool lives.)
        let first = unsafe 1 + Int((0 &- UInt(bitPattern: region.baseAddress! + 1)) & 15)
        check(unsafe region.load(fromByteOffset: first, as: UInt64.self) == 0x0101_0101_0101, "region pool aligned")
        for k in 1..<first { check(unsafe region[k] == 0xAB, "region pool padding untouched") }
        do throws(PoolError) {
            _ = try pool.allocate(0)
            check(false, "region pool full not reported")
        } catch {
            check(error == .full, "region pool full")
        }
        try pool.free(handles[2])
        check(pool.count == 5, "region pool free")
    }
}

func chained() throws(ArenaError) {
    var arena = try ChainedArena(blockCapacity: 32, maximumCapacity: 256)
    do {
        var first = try arena.allocate(UInt32.self, count: 6)
        first[5] = 5
        var second = try arena.allocate(UInt32.self, count: 12)   // does not fit in the first block
        second[11] = 11
        check(arena.blockCount == 2, "chained second block")
        check(first[5] == 5 && second[11] == 11, "chained spans keep their values")
        let flags = try arena.allocate(repeating: false, count: 3)
        check(!flags[2], "chained repeating")
    }
    do {
        _ = try arena.allocateBytes(byteCount: 512, alignment: 1)
        check(false, "chained maximum not reported")
    } catch {
        check(error == .full, "chained maximum")
    }
    arena.reset(keepingCapacity: false)
    check(arena.blockCount == 1 && arena.used == 0, "chained reset")
}

nonisolated(unsafe) var sharedArena = try! Arena(capacity: 64)
nonisolated(unsafe) var sharedChained = try! ChainedArena(blockCapacity: 16)

@inline(never) func resetShared() { unsafe sharedArena.reset() }
@inline(never) func resetSharedChained() { unsafe sharedChained.reset() }

/// Does nothing in a normal build. In a trap build it must not return.
func trap() throws(ArenaError) {
    #if SMOKE_TRAP_INDEX
    let arena = try Arena(capacity: 64)
    let span = try arena.allocate(UInt8.self, count: 8)
    announceTrap()
    print(span[opaque(8)])
    #elseif SMOKE_TRAP_RESET
    let span = try unsafe sharedArena.allocate(UInt8.self, count: 8)
    announceTrap()
    resetShared()
    print(span[0])
    #elseif SMOKE_TRAP_CHAINED_RESET
    let span = try unsafe sharedChained.allocate(UInt8.self, count: 8)
    announceTrap()
    resetSharedChained()
    print(span[0])
    #endif
    #if SMOKE_TRAP_INDEX || SMOKE_TRAP_RESET || SMOKE_TRAP_CHAINED_RESET
    print("trap did not happen")
    #endif
}

@main struct Smoke {
    static func main() {
        do throws(ArenaError) {
            try arenaOwned(); try initializedAllocation(); try arenaRegion(); try chained()
        } catch { check(false, "arena threw") }
        do throws(PoolError) { try pool(); try poolRegion() } catch { check(false, "pool threw") }
        check(MemoryLayout<Int>.size == 4 || MemoryLayout<Int>.size == 8, "word size")
        do throws(ArenaError) { try trap() } catch { check(false, "trap setup threw") }
        print("embedded smoke ok")
    }
}
