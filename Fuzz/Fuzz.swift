#if canImport(Terasering)
import Terasering
#endif

// libFuzzer entry point. scripts/fuzz-linux.sh compiles this file together with the library sources in one module. The input bytes are read as a program of operations on an Arena or a Pool. Every result is
// compared with a plain reference model. Any difference, and any trap inside the library, ends the process, which
// libFuzzer reports as a crash together with the input that caused it.

/// Reads bytes one at a time. Past the end it returns zero, so every input is a valid program.
private struct Reader {
    let bytes: UnsafeBufferPointer<UInt8>
    var position = 0
    var atEnd: Bool { position >= bytes.count }
    mutating func byte() -> Int {
        defer { position += 1 }
        return position < bytes.count ? Int(bytes[position]) : 0
    }
}

private func mismatch(_ what: String) -> Never {
    fatalError("model mismatch: \(what)")
}

private func fuzzArena(_ r: inout Reader) {
    let capacity = 1 + r.byte() * 4 + r.byte() % 4
    guard var arena = try? Arena(capacity: capacity) else { return }
    var used: Int128 = 0
    while !r.atEnd {
        if r.byte() % 16 == 0 {
            arena.reset()
            used = 0
            continue
        }
        var size = r.byte()
        var align = [1, 2, 4, 8, 16][r.byte() % 5]
        switch r.byte() % 8 {
        case 0: align = [0, 3, 5, 12, 32, -1][r.byte() % 6]
        case 1: size = [0, -3, Int.max, Int.max - 7, Int.min][r.byte() % 5]
        default: break
        }
        // Three ways in: offsets (unsafe mode), raw spans and typed spans (safe mode). Same model for all.
        let path = r.byte() % 3
        var typedStride = 1
        if path == 2 {
            // Typed: `size` is the element count, the element type fixes size and alignment.
            let kind = r.byte() % 5
            typedStride = [1, 2, 4, 8, 16][kind]
        }
        var expected: ArenaError? = nil
        var expectedStart = -1
        var expectedEnd = used
        if path == 2 {
            let count = size
            if count <= 0 { expected = .invalidArgument }
            else if Int128(typedStride) * Int128(count) > Int128(Int.max) { expected = .full }
            else {
                var start = used
                while start % Int128(typedStride) != 0 { start += 1 }
                let end = start + Int128(typedStride) * Int128(count)
                if end > Int128(capacity) { expected = .full } else { expectedStart = Int(start); expectedEnd = end }
            }
        } else if size <= 0 || align <= 0 || align > 16 || (align & (align - 1)) != 0 {
            expected = .invalidArgument
        } else {
            var start = used
            while start % Int128(align) != 0 { start += 1 }
            let end = start + Int128(size)
            if end > Int128(capacity) { expected = .full } else { expectedStart = Int(start); expectedEnd = end }
        }
        var got: ArenaError? = nil
        switch path {
        case 0:
            var offset = -1
            do { offset = try arena.alloc(size: size, align: align) } catch { got = error }
            if got == nil && offset != expectedStart { mismatch("arena offset \(offset) expected \(expectedStart)") }
        case 1:
            do {
                var span = try arena.allocateBytes(size: size, align: align)
                if span.byteCount != size { mismatch("raw span byteCount \(span.byteCount) expected \(size)") }
                span.storeBytes(of: 0xAB, toByteOffset: 0, as: UInt8.self)
                span.storeBytes(of: 0xCD, toByteOffset: size - 1, as: UInt8.self)
            } catch { got = error }
        default:
            // The span is written at both ends so that the sanitizer sees any access outside the block.
            func typed<T: BitwiseCopyable>(_ type: T.Type, _ fill: T) {
                do {
                    var span = try arena.allocate(type, count: size)
                    if span.count != size { mismatch("typed span count \(span.count) expected \(size)") }
                    span[0] = fill
                    span[size - 1] = fill
                } catch { got = error }
            }
            switch typedStride {
            case 1: typed(UInt8.self, 1)
            case 2: typed(UInt16.self, 1)
            case 4: typed(UInt32.self, 1)
            case 8: typed(UInt64.self, 1)
            default: typed(SIMD2<UInt64>.self, SIMD2(1, 2))
            }
        }
        if got != expected { mismatch("arena result path \(path) size \(size) align \(align) expected \(String(describing: expected)) got \(String(describing: got))") }
        if expected == nil { used = expectedEnd }
        if Int128(arena.used) != used { mismatch("arena used \(arena.used) expected \(used)") }
    }
}

private struct Slot { var value = 0; var occupied = false; var generation: UInt32 = 0 }

private func fuzzPool(_ r: inout Reader) {
    let capacity = 1 + r.byte() % 24
    guard var pool = try? Pool<Int>(capacity: capacity) else { return }
    var slots = [Slot](repeating: Slot(), count: capacity)
    var free = Array((0..<capacity).reversed())
    var issued: [PoolHandle] = []

    func handle(_ r: inout Reader) -> PoolHandle {
        switch r.byte() % 6 {
        case 0: return PoolHandle(index: UInt32(capacity + r.byte() % 4), generation: 0)
        case 1: return PoolHandle(index: UInt32(r.byte() % capacity), generation: UInt32(r.byte() % 4))
        case 2: return PoolHandle(index: UInt32.max, generation: UInt32.max)
        default: return issued.isEmpty ? PoolHandle(index: 0, generation: 0) : issued[r.byte() % issued.count]
        }
    }
    func check(_ h: PoolHandle) -> PoolError? {
        let i = Int(h.index)
        if i >= capacity { return .invalidHandle }
        if !slots[i].occupied || slots[i].generation != h.generation { return .stale }
        return nil
    }

    while !r.atEnd {
        switch r.byte() % 8 {
        case 0, 1, 2:
            let v = r.byte()
            var got: PoolError? = nil
            var h = PoolHandle(index: 0, generation: 0)
            do { h = try pool.allocate(v) } catch { got = error }
            if let i = free.popLast() {
                slots[i].value = v; slots[i].occupied = true
                if got != nil || h != PoolHandle(index: UInt32(i), generation: slots[i].generation) { mismatch("pool allocate") }
                issued.append(h)
            } else if got != .full { mismatch("pool allocate when full") }
        case 3, 4:
            let h = handle(&r)
            let expected = check(h)
            var got: PoolError? = nil
            do { try pool.free(h) } catch { got = error }
            if got != expected { mismatch("pool free") }
            if expected == nil {
                slots[Int(h.index)].occupied = false
                slots[Int(h.index)].generation &+= 1
                free.append(Int(h.index))
            }
        case 5:
            let h = handle(&r)
            let expected = check(h)
            var got: PoolError? = nil
            var value = -1
            do { value = try pool.get(h) } catch { got = error }
            if got != expected { mismatch("pool get") }
            if expected == nil && value != slots[Int(h.index)].value { mismatch("pool get value") }
        case 6:
            let h = handle(&r)
            let v = r.byte()
            let expected = check(h)
            var got: PoolError? = nil
            do { try pool.set(h, v) } catch { got = error }
            if got != expected { mismatch("pool set") }
            if expected == nil { slots[Int(h.index)].value = v }
        default:
            if r.byte() % 4 == 0 {
                pool.reset()
                for i in 0..<capacity where slots[i].occupied {
                    slots[i].occupied = false
                    slots[i].generation &+= 1
                }
                free = Array((0..<capacity).reversed())
            }
        }
        if pool.count != slots.filter(\.occupied).count { mismatch("pool count") }
    }
}

@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzOneInput(_ data: UnsafePointer<UInt8>?, _ size: Int) -> CInt {
    guard let data, size > 0 else { return 0 }
    var reader = Reader(bytes: UnsafeBufferPointer(start: data, count: size))
    if reader.byte() % 2 == 0 { fuzzArena(&reader) } else { fuzzPool(&reader) }
    return 0
}

