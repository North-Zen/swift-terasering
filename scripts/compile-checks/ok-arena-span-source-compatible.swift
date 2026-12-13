// expect: compile
// run-output: total 6, first 1, last 3, layout true true, generic 2, simd 1, point 2.0, again 2
// Client code written for 0.5.2, when ArenaSpan was a struct with `Element: FullyInhabited`, compiles unchanged now
// that ArenaSpan is a type alias of ArenaValues. The last two declarations rely on the requirement being inferred
// from ArenaSpan<T> (Measured, Swift 6.4.3: both fail to compile if ArenaSpan itself is relaxed to BitwiseCopyable,
// which is why the alias exists).
import Terasering

struct Point { var x: Float; var y: Float }
extension Point: FullyInhabited {}
extension SIMD4: @retroactive FullyInhabited where Scalar == Float {}

func total<T: FullyInhabited & Numeric>(_ s: borrowing ArenaSpan<T>) -> T { var t: T = 0; for i in s.indices { t += s[i] }; return t }
func firstOf<T>(_ s: borrowing ArenaSpan<T>) -> T { s[0] }
extension ArenaSpan where Element == Int { var last: Int { self[count - 1] } }
extension ArenaSpan where Element: FullyInhabited { var ok: Bool { Element.hasValidLayout } }
func viaGeneric<T: FullyInhabited>(_ arena: borrowing Arena, _ t: T.Type) throws(ArenaError) -> Int {
    let s: ArenaSpan<T> = try arena.allocate(t, count: 2)
    return s.count
}
// These two depend on `T: FullyInhabited` being inferred from `ArenaSpan<T>`.
func again<T>(_ s: borrowing ArenaSpan<T>, _ arena: borrowing Arena) throws(ArenaError) -> Int { try arena.allocate(T.self, count: s.count).count }
extension ArenaSpan { var valid: Bool { Element.hasValidLayout } }

let a = try Arena(capacity: 256)
do {
    var s = try a.allocate(Int.self, count: 3); s[0] = 1; s[1] = 2; s[2] = 3
    var p = try a.allocate(Point.self, count: 1); p[0] = Point(x: 1, y: 2)
    let v = try a.allocate(SIMD4<Float>.self, count: 1)
    let pair = try a.allocate(UInt8.self, count: 2)
    print("total \(total(s)), first \(firstOf(s)), last \(s.last), layout \(s.ok) \(s.valid), generic \(try viaGeneric(a, UInt8.self)), simd \(v.count), point \(p[0].y), again \(try again(pair, a))")
}
