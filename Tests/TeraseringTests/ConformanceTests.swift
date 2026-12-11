import Testing
@testable import Terasering

// Runs every case of vectors/arena.json and vectors/pool.json (SPEC.md section 7).

private func errorName(_ e: ArenaError) -> String {
    switch e {
    case .invalidArgument: "InvalidArgument"
    case .outOfMemory: "OutOfMemory"
    case .full: "Full"
    }
}

private func errorName(_ e: PoolError) -> String {
    switch e {
    case .invalidArgument: "InvalidArgument"
    case .outOfMemory: "OutOfMemory"
    case .full: "Full"
    case .invalidHandle: "InvalidHandle"
    case .stale: "Stale"
    }
}

@Suite struct ConformanceTests {
    @Test func arenaVectors() throws {
        let cases = try loadVectors("arena")
        #expect(cases.count == 16)
        #expect(cases.map(\.ops.count).reduce(0, +) == 65)   // a vector that silently lost its ops would show here
        for c in cases {
            if let want = c.createError {
                do { _ = try Arena(capacity: c.capacity); Issue.record("\(c.name): expected \(want)") }
                catch { #expect(errorName(error) == want, "\(c.name)") }
                continue
            }
            var arena = try Arena(capacity: c.capacity)
            for (n, op) in c.ops.enumerated() {
                let label = "\(c.name) op \(n) (\(op.op))"
                switch op.op {
                case "alloc":
                    do {
                        let off = try arena.allocateOffset(byteCount: op.size, alignment: op.align)
                        #expect(op.expectedError == nil, "\(label): expected \(op.expectedError ?? "")")
                        #expect(op.expectedOffset == off, "\(label)")
                    } catch {
                        #expect(op.expectedError == errorName(error), "\(label)")
                    }
                case "reset":
                    arena.reset()
                    #expect(op.expectedOK, "\(label)")
                case "used":
                    #expect(op.expectedValue == arena.used, "\(label)")
                default:
                    Issue.record("\(label): unknown op")
                }
            }
        }
    }

    @Test func poolVectors() throws {
        let cases = try loadVectors("pool")
        #expect(cases.count == 17)
        #expect(cases.map(\.ops.count).reduce(0, +) == 80)
        for c in cases {
            if let want = c.createError {
                do { _ = try Pool<Int>(capacity: c.capacity); Issue.record("\(c.name): expected \(want)") }
                catch { #expect(errorName(error) == want, "\(c.name)") }
                continue
            }
            var pool = try Pool<Int>(capacity: c.capacity)
            var bound: [String: PoolHandle<Int>] = [:]

            for (n, op) in c.ops.enumerated() {
                let label = "\(c.name) op \(n) (\(op.op))"
                var handle = PoolHandle<Int>(index: .max, generation: .max)
                if let name = op.handleName {
                    guard let h = bound[name] else { Issue.record("\(label): unbound handle \(name)"); continue }
                    handle = h
                } else if let lit = op.handleLiteral {
                    guard let i = UInt32(exactly: lit.index), let g = UInt32(exactly: lit.generation) else {
                        Issue.record("\(label): literal handle outside UInt32"); continue
                    }
                    handle = PoolHandle<Int>(index: i, generation: g)
                }
                do {
                    switch op.op {
                    case "allocate":
                        let h = try pool.allocate(op.value)
                        if let key = op.bindAs { bound[key] = h }
                        let want = op.expectedHandle
                        #expect(want != nil && Int(h.index) == want!.index && Int(h.generation) == want!.generation,
                                "\(label): got \(h)")
                    case "free":
                        try pool.free(handle)
                        #expect(op.expectedOK, "\(label)")
                    case "get":
                        let v = try pool.get(handle)
                        #expect(op.expectedValue == v, "\(label)")
                    case "set":
                        try pool.set(handle, to: op.value)
                        #expect(op.expectedOK, "\(label)")
                    case "count":
                        #expect(op.expectedValue == pool.count, "\(label)")
                    case "reset":
                        pool.reset()
                        #expect(op.expectedOK, "\(label)")
                    default:
                        Issue.record("\(label): unknown op")
                    }
                    #expect(op.expectedError == nil, "\(label): expected \(op.expectedError ?? "")")
                } catch {
                    #expect(op.expectedError == errorName(error), "\(label)")
                }
            }
        }
    }
}
