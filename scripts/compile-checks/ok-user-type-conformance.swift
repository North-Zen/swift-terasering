// expect: compile
// strict-memory-safety
import Terasering

struct Point { var x: Float; var y: Float }
extension Point: FullyInhabited {}   // the caller's promise that every bit pattern is a valid Point (not checked by the compiler)

func run() throws -> Float {
    let arena = try Arena(capacity: 64)
    let points = try arena.allocate(Point.self, count: 2)
    points[0] = Point(x: 1, y: 2)
    return points[0].x + points[0].y
}
print(try run())
