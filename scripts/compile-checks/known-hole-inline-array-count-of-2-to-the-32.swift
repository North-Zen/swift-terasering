// expect: compile
// run-output: same type at run time: true, unspecialized allocate accepted it: true
// KNOWN HOLE in Swift itself (found 2026-12-13; Swift 6.4.3, macOS). An InlineArray whose count is 2^32 or more is, at
// run time, the same type as the InlineArray whose count is that count modulo 2^32: `InlineArray<4294967297, UInt8>`
// passed to a generic function is `InlineArray<1, UInt8>`, stride 1. Code specialized for the concrete type sees the
// real count. Where `allocate` is not specialized (a debug build, or a generic caller the optimizer does not
// specialize, forced here with @_optimize(none)), the size check sees the small type and passes, and the arena hands
// out 1 byte for a value whose subscript accepts 4294967297 indices. This holds for allocate(_:count:) since 0.5.0
// and for the initializing allocation alike; no library check can see the real count there. Rule: never use an
// InlineArray with a count of 2^32 or more. Nothing here touches the region. If this starts to print false, update
// docs/USAGE.md ("Initialized memory"), the ArenaElement documentation and STABILITY.
import Terasering

@_optimize(none) func opaqueType<T>(_ t: T.Type) -> Any.Type { T.self }

@_optimize(none) func unspecializedAccepts<T: FullyInhabited>(_ t: T.Type) -> Bool {
    do {
        let arena = try Arena(capacity: 64)
        let s = try arena.allocate(t, count: 1)
        return s.count == 1 && arena.used == 1
    } catch { return false }
}

if #available(macOS 26, *) {
    let same = opaqueType(InlineArray<4294967297, UInt8>.self) == opaqueType(InlineArray<1, UInt8>.self)
    print("same type at run time: \(same), unspecialized allocate accepted it: \(unspecializedAccepts(InlineArray<4294967297, UInt8>.self))")
}
