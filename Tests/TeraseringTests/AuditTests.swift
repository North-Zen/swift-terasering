import Testing
@testable import Terasering

// Tests added after the audit of 2026-12-11. Each one closes a gap found by mutation testing or by a reviewer.

/// Size 9, stride 16, alignment 8: size, stride and alignment all differ, so using one in place of another shows.
private struct Odd { var a: Int64; var b: UInt8 }
extension Odd: FullyInhabited {}

private func arenaError(_ body: () throws(ArenaError) -> Void) -> ArenaError? {
    do { try body(); return nil } catch { return error }
}
private func poolError(_ body: () throws(PoolError) -> Void) -> PoolError? {
    do { try body(); return nil } catch { return error }
}

@Suite struct ArenaLayoutTests {
    @Test func typedAllocationUsesStrideAndAlignment() throws {
        #expect(MemoryLayout<Odd>.size == 9 && MemoryLayout<Odd>.stride == 16 && MemoryLayout<Odd>.alignment == 8)
        let a = try Arena(capacity: 256)
        do {
            var s = try a.allocate(Odd.self, count: 3)
            #expect(s.count == 3)
            s[2] = Odd(a: 7, b: 9)
            #expect(s[2].a == 7 && s[2].b == 9)
        }
        #expect(a.used == 48)                              // 3 times the stride, not 3 times the size (27)
        _ = try a.allocateBytes(byteCount: 1, alignment: 1)
        #expect(a.used == 49)
        _ = try a.allocate(Odd.self, count: 1)
        #expect(a.used == 72)                              // aligned up to 56 (alignment 8), then one stride
    }

    @Test func everyStandardConformanceCanBeAllocated() throws {
        let a = try Arena(capacity: 1024)
        func check<T: FullyInhabited & Equatable>(_ type: T.Type, _ value: T) throws {
            var s = try a.allocate(type, count: 2)
            s[1] = value
            #expect(s[1] == value, "\(T.self)")
        }
        try check(Int8.self, -3); try check(Int16.self, -3); try check(Int32.self, -3); try check(Int64.self, -3)
        try check(Int.self, -3); try check(UInt8.self, 3); try check(UInt16.self, 3); try check(UInt32.self, 3)
        try check(UInt64.self, 3); try check(UInt.self, 3); try check(Float.self, 1.5); try check(Double.self, 1.5)
        try check(Int128.self, -3); try check(UInt128.self, 3)
    }

    @Test func zeroCountIsRejectedBeforeTheSizeIsComputed() throws {
        let a = try Arena(capacity: 64)
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: 0) } == .invalidArgument)
        // Int.min * 8 overflows; the count check must come first, so the error is invalidArgument and not full.
        #expect(arenaError { () throws(ArenaError) in _ = try a.allocate(UInt64.self, count: Int.min) } == .invalidArgument)
        #expect(a.used == 0)
    }

    @Test func deprecatedNamesStillWork() throws {
        var a = try Arena(capacity: 64)
        #expect(try a.alloc(size: 4, align: 4) == 0)
        do { _ = try a.allocateBytes(size: 4, align: 4) }
        #expect(a.used == 8)
    }
}

@Suite struct PoolLayoutTests {
    /// The four regions of the block are inside it, aligned for their types and do not overlap.
    func checkLayout<E: BitwiseCopyable>(_ type: E.Type, capacity: Int) {
        guard let l = Pool<E>.layout(capacity: capacity) else { Issue.record("no layout for \(E.self) \(capacity)"); return }
        let elementsEnd = MemoryLayout<E>.stride * capacity
        let note = Comment(rawValue: "\(E.self) capacity \(capacity)")
        #expect(l.generations >= elementsEnd, note)
        #expect(l.generations % MemoryLayout<UInt32>.alignment == 0, note)
        #expect(l.occupied == l.generations + 4 * capacity, note)
        #expect(l.freeStack >= l.occupied + capacity, note)
        #expect(l.freeStack % MemoryLayout<UInt32>.alignment == 0, note)
        #expect(l.total == l.freeStack + 4 * capacity, note)
    }

    @Test func regionsAreAlignedAndDisjoint() {
        for capacity in [1, 2, 3, 5, 7, 8, 13, 100] {
            checkLayout(UInt8.self, capacity: capacity)
            checkLayout(UInt16.self, capacity: capacity)
            checkLayout(Odd.self, capacity: capacity)
            checkLayout(Int.self, capacity: capacity)
        }
    }

    @Test func elementsAreAligned() throws {
        let p = try Pool<Odd>(capacity: 5)
        #expect(UInt(bitPattern: p.base) % 16 == 0)
        #expect(UInt(bitPattern: p.elements) % UInt(MemoryLayout<Odd>.alignment) == 0)
        #expect(UInt(bitPattern: p.generations) % 4 == 0)
        #expect(UInt(bitPattern: p.freeStack) % 4 == 0)
    }

    @Test func capacityBoundsAreExact() {
        // Creating a pool of 4294967295 slots would need about 20 GB, so the rule is tested directly.
        #expect(Pool<UInt8>.isValidCapacity(4_294_967_295))
        #expect(!Pool<UInt8>.isValidCapacity(4_294_967_296))
        #expect(Pool<UInt8>.isValidCapacity(1))
        #expect(!Pool<UInt8>.isValidCapacity(0))
        #expect(!Pool<UInt8>.isValidCapacity(-1))
    }

    @Test func oddElementsRoundTrip() throws {
        var p = try Pool<Odd>(capacity: 7)
        var handles: [Pool<Odd>.Handle] = []
        for i in 0..<7 { handles.append(try p.allocate(Odd(a: Int64(i) * 1000, b: UInt8(i)))) }
        for (i, h) in handles.enumerated() {
            let v = try p.get(h)
            #expect(v.a == Int64(i) * 1000 && v.b == UInt8(i))
        }
    }
}

@Suite struct PoolApiTests {
    @Test func freeReturnsTheValue() throws {
        var p = try Pool<Int>(capacity: 2)
        let h = try p.allocate(42)
        try p.set(h, to: 43)
        #expect(try p.free(h) == 43)
        #expect(poolError { () throws(PoolError) in _ = try p.free(h) } == .stale)
    }

    @Test func handleCarriesTheElementType() throws {
        var p = try Pool<UInt16>(capacity: 1)
        let h: PoolHandle<UInt16> = try p.allocate(5)
        #expect(h == Pool<UInt16>.Handle(index: 0, generation: 0))
        // `PoolHandle<UInt16>` and `PoolHandle<Int>` are different types: giving one to the other pool does not
        // compile (scripts/compile-checks/fail-handle-of-other-element-type.swift).
    }

    @Test func largestIndexIsInvalidNotATrap() throws {
        var p = try Pool<Int>(capacity: 3)
        let big = Pool<Int>.Handle(index: .max, generation: 0)
        #expect(poolError { () throws(PoolError) in _ = try p.get(big) } == .invalidHandle)
        #expect(poolError { () throws(PoolError) in _ = try p.free(big) } == .invalidHandle)
        #expect(poolError { () throws(PoolError) in try p.set(big, to: 1) } == .invalidHandle)
        let edge = Pool<Int>.Handle(index: 3, generation: 0)
        #expect(poolError { () throws(PoolError) in _ = try p.get(edge) } == .invalidHandle)
    }

    @Test func oldHandlesAreStaleAfterResetForEveryOperation() throws {
        var p = try Pool<Int>(capacity: 2)
        let h = try p.allocate(1)
        p.reset()
        #expect(poolError { () throws(PoolError) in _ = try p.get(h) } == .stale)
        #expect(poolError { () throws(PoolError) in try p.set(h, to: 2) } == .stale)
        #expect(poolError { () throws(PoolError) in _ = try p.free(h) } == .stale)
        #expect(p.count == 0)
    }

    @Test func deprecatedNamesStillWork() throws {
        var p = try Pool<Int>(capacity: 2)
        let h = try p.allocate(1)
        try p.set(h, 2)
        #expect(try p.get(h) == 2)
        unsafe p.unsafeSet(index: 0, 3)
        #expect(unsafe p.unsafeGet(index: 0) == 3)
    }
}

#if DEBUG
/// The unsafe accessors check their argument only with `assert`, which exists in debug builds. These tests run the
/// call in a child process and expect it to stop. In release builds the check is compiled out (documented).
@Suite struct DebugAssertionTests {
    @Test func unsafePointerPastTheEndStops() async {
        await #expect(processExitsWith: .failure) {
            let a = try Arena(capacity: 16)
            _ = unsafe a.unsafePointer(at: 16)
        }
    }

    @Test func unsafeGetPastTheEndStops() async {
        await #expect(processExitsWith: .failure) {
            let p = try Pool<Int>(capacity: 2)
            _ = unsafe p.unsafeGet(at: 2)
        }
    }

    @Test func unsafeSetBelowZeroStops() async {
        await #expect(processExitsWith: .failure) {
            var p = try Pool<Int>(capacity: 2)
            unsafe p.unsafeSet(at: -1, to: 0)
        }
    }

    @Test func lastValidIndexDoesNotStop() async {
        await #expect(processExitsWith: .success) {
            var p = try Pool<Int>(capacity: 2)
            unsafe p.unsafeSet(at: 1, to: 5)
            let a = try Arena(capacity: 16)
            _ = unsafe a.unsafePointer(at: 15)
        }
    }
}
#endif
