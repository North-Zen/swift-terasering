import Testing
import Terasering

// Initializing allocation of Arena: allocate(repeating:count:) for ArenaElement types (Bool, enums, optionals) and
// allocateZeroed(_:count:) for FullyInhabited types. What the compiler refuses is checked by
// scripts/check-safety-compile.sh.

private enum Direction: UInt8 { case north, east, south, west }
extension Direction: ArenaElement {}

private struct Cell { var open: Bool; var heading: Direction; var cost: Int32? }
extension Cell: ArenaElement {}

private struct Point { var x: Float; var y: Float }
extension Point: FullyInhabited {}
extension Point: ArenaElement {}   // a type may conform to both

private func arenaError(_ body: () throws(ArenaError) -> Void) -> ArenaError? {
    do { try body(); return nil } catch { return error }
}

@Suite struct InitializedAllocationTests {
    @Test func repeatingSetsEveryValue() throws {
        let a = try Arena(capacity: 256)
        var flags = try a.allocate(repeating: true, count: 9)
        #expect(flags.count == 9)
        var all = true
        for i in flags.indices { all = all && flags[i] }
        #expect(all)
        flags[3] = false
        #expect(!flags[3] && flags[4])

        let headings = try a.allocate(repeating: Direction.west, count: 3)
        #expect(headings[0] == .west && headings[2] == .west)

        var costs = try a.allocate(repeating: Int32?.none, count: 4)
        #expect(costs[0] == nil && costs[3] == nil)
        costs[1] = 7
        #expect(costs[1] == 7 && costs[2] == nil)

        let cells = try a.allocate(repeating: Cell(open: true, heading: .south, cost: nil), count: 2)
        #expect(cells[1].open && cells[1].heading == .south && cells[1].cost == nil)

        let points = try a.allocate(repeating: Point(x: 1.5, y: -2), count: 2)
        #expect(points[1].x == 1.5 && points[1].y == -2)
    }

    @Test func repeatingOverwritesOldBytes() throws {
        var a = try Arena(capacity: 64)
        do {
            var dirty = try a.allocate(UInt8.self, count: 64)
            for i in dirty.indices { dirty[i] = 5 }   // 5 is not a valid Bool byte
        }
        a.reset()
        var flags = try a.allocate(repeating: false, count: 64)   // var: the arena is a var (docs/USAGE.md, "ArenaSpan")
        var any = false
        for i in flags.indices { any = any || flags[i] }
        #expect(!any)
        let bytes = flags.span.withUnsafeBytes { Array($0) }
        #expect(bytes == Array(repeating: 0, count: 64))
    }

    @Test func zeroedClearsOldBytes() throws {
        var a = try Arena(capacity: 64)
        do {
            var dirty = try a.allocate(UInt8.self, count: 64)
            for i in dirty.indices { dirty[i] = 0xAB }
        }
        a.reset()
        _ = try a.allocate(UInt8.self, count: 1)   // the next one starts at an aligned offset
        var words = try a.allocateZeroed(UInt64.self, count: 5)
        #expect(a.used == 48)
        var sum: UInt64 = 0
        for i in words.indices { sum |= words[i] }
        #expect(sum == 0)
        var points = try a.allocateZeroed(Point.self, count: 2)
        #expect(points[0].x == 0 && points[1].y == 0)
    }

    @Test func resultTypesAreTheSameType() throws {
        let a = try Arena(capacity: 64)
        let s: ArenaSpan<Int> = try a.allocate(repeating: 4, count: 2)   // ArenaValues<Int> is ArenaSpan<Int>
        let t: ArenaValues<Int> = try a.allocate(Int.self, count: 2)
        #expect(s[1] == 4 && t.count == 2)
        #expect(a.liveSpanCount == 2)
    }

    @Test func failuresChangeNothing() throws {
        let a = try Arena(capacity: 16)
        _ = try a.allocate(UInt8.self, count: 4)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(repeating: true, count: 0) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(repeating: true, count: -1) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(repeating: UInt64(1), count: 3) } == .full)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(repeating: UInt64(1), count: Int.max) } == .full)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateZeroed(UInt64.self, count: 0) } == .invalidArgument)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateZeroed(UInt64.self, count: 3) } == .full)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateZeroed(UInt64.self, count: Int.max) } == .full)
        #expect(a.used == 4)
        #expect(a.liveSpanCount == 0)
    }

    @Test func failedCallWritesNothing() throws {
        var a = try Arena(capacity: 16)
        do {
            var marks = try a.allocate(UInt8.self, count: 16)
            for i in marks.indices { marks[i] = 0x5A }
        }
        a.reset()
        _ = try a.allocate(UInt8.self, count: 8)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(repeating: UInt32(0), count: 3) } == .full)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocateZeroed(UInt32.self, count: 3) } == .full)
        a.reset()
        var all = try a.allocate(UInt8.self, count: 16)
        var untouched = true
        for i in all.indices { untouched = untouched && all[i] == 0x5A }
        #expect(untouched)
    }

    /// The current Swift compiler computes the size of an InlineArray of 4 GiB or more modulo 2^32, and so the size of
    /// an Optional of one. Its `nil` can be made without touching the array, so this is reachable from safe code. Every
    /// type here has a count below 2^32 (see `ArenaElement` for counts of 2^32 or more): in a release build the
    /// library's check refuses it (`invalidArgument`); in a debug build the run time computes the size right and the
    /// request does not fit (`full`). Either way nothing is handed out.
    @Test func hugeInlineArrayIsRefused() throws {
        guard #available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *) else { return }
        let a = try Arena(capacity: 64)
        func refused(_ body: () throws(ArenaError) -> Void) -> Bool {
            let before = a.used
            let error = arenaError(body)
            #if DEBUG
            return (error == .invalidArgument || error == .full) && a.used == before
            #else
            return error == .invalidArgument && a.used == before
            #endif
        }
        typealias Wrapped = InlineArray<536870912, UInt64>        // 4 GiB, size computed as 0
        typealias Nested = InlineArray<65536, InlineArray<65536, UInt8>>   // 4 GiB of valid 64 KiB rows
        #expect(refused { () throws(ArenaError) in _ = try a.allocate(repeating: Optional<Wrapped>.none, count: 1) })
        #expect(refused { () throws(ArenaError) in _ = try a.allocate(repeating: Optional<Nested>.none, count: 1) })
        #expect(refused { () throws(ArenaError) in _ = try a.allocateZeroed(Wrapped.self, count: 1) })
        #expect(refused { () throws(ArenaError) in _ = try a.allocateZeroed(Nested.self, count: 1) })
        #expect(refused { () throws(ArenaError) in _ = try a.allocate(Wrapped.self, count: 1) })
        #expect(a.used == 0)
        // A normal InlineArray and an optional of one still work.
        var rows = try a.allocate(repeating: InlineArray<4, Bool>(repeating: false), count: 2)
        rows[1][3] = true
        #expect(rows[1][3] && !rows[0][3])
        let maybe = try a.allocate(repeating: Optional<InlineArray<2, UInt16>>.none, count: 1)
        #expect(maybe[0] == nil)
    }
}
