// expect-error: not marked with 'unsafe'
// strict-memory-safety
// Arena(region:) and Pool(capacity:region:) are `@unsafe`: the caller promises that the region outlives the arena or
// pool. Under strict memory safety the call must be marked `unsafe`. (The region's type is unsafe too, so the compiler
// would ask for `unsafe` here in any case; its note names the "unsafe initializer 'init(region:)'".)
import Terasering

func arena(_ region: UnsafeMutableRawBufferPointer) throws -> Int {
    let arena = try Arena(region: region)   // rejected: needs `unsafe`
    return arena.capacity
}
func pool(_ region: UnsafeMutableRawBufferPointer) throws -> Int {
    let pool = try Pool<UInt32>(capacity: 2, region: region)   // rejected: needs `unsafe`
    return pool.capacity
}
let region = UnsafeMutableRawBufferPointer.allocate(byteCount: 128, alignment: 16)
print(try unsafe arena(region), try unsafe pool(region))
