# Usage

```swift
import Terasering

// Arena, safe mode: spans that borrow the arena.
var arena = try Arena(capacity: 4096)
do {
    var numbers = try arena.allocate(UInt64.self, count: 4)   // a span over 32 bytes
    var flags = try arena.allocate(UInt8.self, count: 16)     // several spans can be alive at once
    numbers[0] = 42
    flags[15] = 1
}                                                              // the spans end here
arena.reset()                                                  // does not compile while a span is alive

// Arena, unsafe mode: offsets and raw pointers. The offsets are not checked.
let a = try arena.allocateOffset(byteCount: 8, alignment: 8)     // offset 0
arena.unsafePointer(at: a).storeBytes(of: 42 as UInt64, as: UInt64.self)
let b = try arena.allocateOffset(byteCount: 16, alignment: 16)   // offset 16
arena.reset()                                                    // every offset above is invalid now

// Pool: fixed capacity, generational handles. Checked.
var pool = try Pool<Int>(capacity: 1024)
let h = try pool.allocate(7)                         // a Pool<Int>.Handle
try pool.set(h, to: 8)
let v = try pool.get(h)                              // 8
let old = try pool.free(h)                           // 8, the value the slot held
// pool.get(h) now throws PoolError.stale
```

`Tests/TeraseringTests/UsageExampleTests.swift` runs the same flow, so this page is checked by the test suite.

## Element types in safe mode

`allocate(_:count:)` takes types that conform to `FullyInhabited`: integers and floating point numbers. The memory is
not initialized and safe code can read it, so a `Bool`, an enum or a pointer (which could hold an invalid bit pattern)
is rejected by the compiler. Your own struct of integers and floats can conform:

```swift
struct Point { var x: Float; var y: Float }
extension Point: FullyInhabited {}     // your promise that every bit pattern is a valid Point
```

The compiler cannot check that promise and does not ask you to mark it, so only conform types that keep it. A type
from another module, such as a SIMD vector, needs `@retroactive`:

```swift
extension SIMD4: @retroactive FullyInhabited where Scalar == Float {}
```

For other types use `allocateBytes(byteCount:alignment:)` and build the value yourself, or use unsafe mode.

## Where the arena lives

- **A local variable or a parameter: the safe place.** Spans work, `reset()` while a span is alive does not compile,
  and no other task can reach the arena, also across an `await`.
- **A stored property of an actor, or a global or static variable: do not use safe mode with spans that live across
  an `await`.** The compiler accepts it, but while one call waits, another call to the same actor (or the same global
  actor) can reset the arena and allocate again, and the waiting span then sees the new allocation's bytes (Measured,
  Swift 6.2.4 and 6.4.3; `scripts/compile-checks/known-hole-*.swift`). Without an `await`, a `reset()` while a span is
  alive is refused in the same function (global) or traps at run time (actor), but that is not enough to rely on.
- A stored property of a class: the compiler refuses to hand out a span ("escapes its scope").

For an actor, take the arena out into a local for the work and put it back (Measured on macOS, Swift 6.2.3: this
compiles, runs correctly, and puts the arena back after an `ArenaError.full`). A `defer` that puts it back does not
compile ("missing reinitialization of closure capture"), hence the explicit error handling:

```swift
actor Encoder {
    var arena: Arena? = try! Arena(capacity: 4096)
    func encode(count: Int) throws(ArenaError) -> UInt8 {
        var local = arena.take()!          // the actor no longer holds it: a reentrant call finds nil
        var result: UInt8 = 0
        var failure: ArenaError? = nil
        do throws(ArenaError) {
            var span = try local.allocate(UInt8.self, count: count)
            span[0] = 7
            result = span[0]
        } catch { failure = error }
        local.reset()
        arena = consume local              // put back, also after an error
        if let failure { throw failure }
        return result
    }
}
```

A reentrant call during an `await` in such a method finds `nil` instead of the arena, so it cannot reset it under a
live span. Unsafe mode works anywhere, under your own rules.

## Moving to another task

An `Arena` or a `Pool` has one owner. You can move it to another task, and the compiler rejects any use that would
share it:

```swift
func work(_ arena: consuming sending Arena) async { /* ... */ }
let arena = try Arena(capacity: 4096)
await work(arena)        // moved; using `arena` after this line does not compile
```

`Arena` declares its `Sendable` conformance unavailable. Do not add `@unchecked Sendable` to it in your code: the
compiler only warns, and the arena is not safe to share.

## Ownership

`Arena` and `Pool` are noncopyable. The block is released exactly once, when the owner ends. To end it earlier, use
`consume`:

```swift
var arena = try Arena(capacity: 4096)
_ = consume arena          // block released here; using `arena` afterwards does not compile
```

## Errors

Operations use typed `throws`. `Arena` throws `ArenaError` (`invalidArgument`, `outOfMemory`, `full`). `Pool` throws
`PoolError` (`invalidArgument`, `outOfMemory`, `full`, `invalidHandle`, `stale`). These are the error names of the
specification, and the set is closed: a new case would be a new major version. A failed call changes no state.

## Renamed in 0.3.0

The 0.2.0 names still compile, with a deprecation warning that names the replacement. They will be removed in 0.4.0.

| 0.2.0 | 0.3.0 |
| :-- | :-- |
| `arena.alloc(size:align:)` | `arena.allocateOffset(byteCount:alignment:)` |
| `arena.allocateBytes(size:align:)` | `arena.allocateBytes(byteCount:alignment:)` |
| `AnyBitPattern` | `FullyInhabited` |
| `pool.set(h, v)` | `pool.set(h, to: v)` |
| `pool.unsafeGet(index:)` | `pool.unsafeGet(at:)` |
| `pool.unsafeSet(index:_:)` | `pool.unsafeSet(at:to:)` |
| `PoolHandle` | `PoolHandle<Element>` (or `Pool<Element>.Handle`); no compatibility name, the type changed |
| `ScopeGuard` | deprecated, removed in 0.4.0: use `defer`, or copy the 20 lines into your project |

## What to know before using it

- Arena memory is not zeroed or initialized. Pool slots hold only the values you store.
- Elements are not destroyed. `Pool<Element>` needs `Element: BitwiseCopyable`. Put plain values in an arena.
- Unsafe mode: `allocateOffset` checks its arguments like safe mode does, but the offsets it returns are not tied to
  the arena. `unsafePointer(at:)`, `Pool.unsafeGet(at:)` and `Pool.unsafeSet(at:to:)` check the offset or index only
  with a debug assertion, which release builds remove. An offset used after `reset` is not detected. These three are
  marked `@unsafe`: if your target is built with strict memory safety, call them as
  `unsafe arena.unsafePointer(at: offset)`.
- Safe mode spans must not outlive the code that borrowed them; the compiler enforces that. Client code cannot return
  a span from a function.
- No locking. The types are not `Sendable`, so sharing one between concurrent tasks does not compile.
- A pool handle can name another value only after the 32-bit generation of its slot wraps, after 4294967296 frees of
  that single slot. A handle from one pool used on another pool of the same element type is not detected.
- `Pool.init` is O(capacity) and touches the bookkeeping of every slot. Very large capacities need memory for that.
- Measured results and their limits are in [RESULTS.md](RESULTS.md).
