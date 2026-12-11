// expect-error: data race
import Terasering

func run() throws {
    var pool = try Pool<Int>(capacity: 4)
    Task.detached { _ = pool.count }   // the pool moves into the task
    _ = try pool.allocate(1)           // rejected: it is still used here
}
try run()
