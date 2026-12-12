// expect-error: is unavailable in Swift
// swift-language-mode: 5
// A client built in Swift 5 language mode. There the compiler does not stop two threads from sharing an arena or a
// pool (the cursor and the live-span count would race), so since 0.5.1 the library's types are unavailable in that
// mode (`@available(swift, introduced: 6.0)`), and such a client does not compile.
import Terasering

let arena = try Arena(capacity: 64)              // rejected: Arena is unavailable in Swift 5 mode
let pool = try Pool<Int>(capacity: 4)            // rejected: Pool too
print(arena.capacity, pool.capacity)
