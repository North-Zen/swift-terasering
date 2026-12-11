// expect: compile
// strict-memory-safety
import Terasering

// The example from the FullyInhabited documentation.
extension SIMD4: @retroactive FullyInhabited where Scalar == Float {}

func run() throws -> Float {
    let arena = try Arena(capacity: 64)
    var s = try arena.allocate(SIMD4<Float>.self, count: 1)
    s[0] = SIMD4(1, 2, 3, 4)
    return s[0].sum()
}
print(try run())
