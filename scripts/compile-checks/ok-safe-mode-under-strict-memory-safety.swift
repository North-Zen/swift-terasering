// expect: compile
// strict-memory-safety
import Terasering

// Safe mode needs no `unsafe` acknowledgement, even when the caller builds with strict memory safety and warnings as errors.
func run() throws -> Int {
    var arena = try Arena(capacity: 64)
    var total = 0
    do {
        let numbers = try arena.allocate(UInt64.self, count: 4)
        numbers[0] = 7
        total = Int(numbers[0])
    }
    arena.reset()
    var pool = try Pool<Int>(capacity: 4)
    let handle = try pool.allocate(5)
    return total + (try pool.get(handle))
}
print(try run())
