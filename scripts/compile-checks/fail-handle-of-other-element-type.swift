// expect-error: cannot convert value of type 'PoolHandle<Int>'
import Terasering

func run() throws {
    var ints = try Pool<Int>(capacity: 2)
    let floats = try Pool<Float>(capacity: 2)
    let handle = try ints.allocate(1)
    _ = try floats.get(handle)   // rejected: a handle names its pool's element type
}
try run()
