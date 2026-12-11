// expect-error: data race
import Terasering

func run() throws {
    var pool = try Pool<Int>(capacity: 4)
    Task.detached { _ = pool.count }   // rejected: the pool moves into the task, and
    _ = try pool.allocate(1)           // it is still used here
}
try run()
