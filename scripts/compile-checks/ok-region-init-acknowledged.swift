// expect: compile
// strict-memory-safety
// An arena and a pool over memory the program provides, built with strict memory safety and warnings as errors, with
// `unsafe` written at the call. Neither releases the region when its life ends: the program reads the region
// afterwards and releases it itself. (Tests/TeraseringTests/RegionTests.swift runs the same steps.)
import Terasering

func run() throws {
    let region = UnsafeMutableRawBufferPointer.allocate(byteCount: 128, alignment: 16)
    defer { unsafe region.deallocate() }
    do {
        let arena = try unsafe Arena(region: region)
        var span = try arena.allocate(UInt8.self, count: 2)
        span[0] = 7
        span[1] = 7
    }
    print("region bytes after the arena:", unsafe region[16], unsafe region[17], terminator: ", ")
    do {
        var pool = try unsafe Pool<UInt32>(capacity: 2, region: region)
        _ = try pool.allocate(9)
    }
    print("after the pool:", unsafe region.load(as: UInt32.self))
}
try run()
