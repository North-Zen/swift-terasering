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

// Arena, unsafe mode: offsets and raw pointers. Nothing checks them.
let a = try arena.alloc(size: 8, align: 8)          // offset 0
arena.unsafePointer(at: a).storeBytes(of: 42 as UInt64, as: UInt64.self)
let b = try arena.alloc(size: 16, align: 16)        // offset 16
arena.reset()                                        // every offset above is invalid now

// Pool: fixed capacity, generational handles. Checked.
var pool = try Pool<Int>(capacity: 1024)
let h = try pool.allocate(7)
try pool.set(h, 8)
let v = try pool.get(h)                              // 8
try pool.free(h)
// pool.get(h) now throws PoolError.stale
```

## Element types in safe mode

`allocate(_:count:)` takes types that conform to `AnyBitPattern`: integers and floating point numbers. The memory is not
initialized and safe code can read it, so a `Bool`, an enum or a pointer (which could hold an invalid bit pattern) is
rejected by the compiler. Your own struct of integers and floats can conform:

```swift
struct Point { var x: Float; var y: Float }
extension Point: AnyBitPattern {}     // your promise that every bit pattern is a valid Point
```

The compiler cannot check that promise and does not ask you to mark it, so only conform types that keep it. For other
types use `allocateBytes` and build the value yourself, or use unsafe mode.

An arena stored in a class property or a global cannot hand out spans (the compiler reports that the span escapes its
scope). Keep the arena in a local variable or pass it as a parameter. Unsafe mode works anywhere.

## Moving to another task

An `Arena` or a `Pool` has one owner. You can move it to another task, and the compiler rejects any use that would
share it:

```swift
func work(_ arena: consuming sending Arena) async { /* ... */ }
let arena = try Arena(capacity: 4096)
await work(arena)        // moved; using `arena` after this line does not compile
```

## Ownership

`Arena`, `Pool` and `ScopeGuard` are noncopyable. The block is released exactly once, when the owner ends. To end it
earlier, use `consume`:

```swift
var arena = try Arena(capacity: 4096)
_ = consume arena          // block released here; using `arena` afterwards does not compile
```

## Errors

Operations use typed `throws`. `Arena` throws `ArenaError` (`invalidArgument`, `outOfMemory`, `full`). `Pool` throws
`PoolError` (`invalidArgument`, `outOfMemory`, `full`, `invalidHandle`, `stale`). A failed call changes no state.

## What to know before using it

- Arena memory is not zeroed or initialized. Pool slots hold only the values you store.
- Elements are not destroyed. `Pool<Element>` needs `Element: BitwiseCopyable`. Put plain values in an arena.
- Unsafe mode (`alloc`, `unsafePointer(at:)`, `Pool.unsafeGet`, `Pool.unsafeSet`) does not check its arguments in release builds. An offset used after `reset` is not detected. `unsafePointer(at:)`, `unsafeGet` and `unsafeSet` are marked `@unsafe`: if your target is built with strict memory safety, call them as `unsafe arena.unsafePointer(at: offset)`.
- Safe mode spans must not outlive the code that borrowed them; the compiler enforces that. Client code cannot return a span from a function.
- No locking. The types are not `Sendable`, so sharing one between concurrent tasks does not compile, but a shared copy made some other way is not protected.
- A pool handle can name another value only after the 32-bit generation of its slot wraps, after 4294967296 frees of
  that single slot.
- `Pool.init` is O(capacity) and touches the bookkeeping of every slot. Very large capacities need memory for that.
- `ScopeGuard` allocates when its closure captures values. It is for setup and teardown, not for the hot path.
- Measured results and their limits are in [RESULTS.md](RESULTS.md).
