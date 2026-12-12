# Usage

<!-- compile -->
```swift
import Terasering

// Arena, safe mode: ArenaSpans that borrow the arena.
var arena = try Arena(capacity: 4096)
do {
    var numbers = try arena.allocate(UInt64.self, count: 4)   // an ArenaSpan<UInt64> over 32 bytes
    var flags = try arena.allocate(UInt8.self, count: 16)     // several spans can be alive at once
    numbers[0] = 42
    flags[15] = 1
}                                                              // the spans end here
arena.reset()                                                  // refused while a span is alive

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

`InlineArray` is `FullyInhabited` when its element is; the library provides that conformance (since 0.5.0), so do not
write your own. The current Swift compiler computes the size of an `InlineArray` of 4 GiB or more modulo 2^32; the
library checks the size and `allocate` throws `invalidArgument` for such a type (Measured:
`ok-huge-inline-array-refused`). A struct of your own that contains such an array is not checked: never conform one.

For other types use `allocateBytes(byteCount:alignment:)` and build the value yourself, or use unsafe mode.

## ArenaSpan

`allocate` and `allocateBytes` return an `ArenaSpan<Element>`: `count`, `indices`, a checked subscript (writing needs
a `var`, so that no write happens while a borrowed `Span` view is alive), and two
borrowed standard views, `span` (`Span`) and `mutableSpan` (`MutableSpan`), for code that takes those. An
`ArenaSpan` is noncopyable and cannot leave the scope that made it. While one is alive, `reset()` on its arena and the
end of the arena's life are refused by the compiler where it can see that, and stop the program (a trap) everywhere
else.

A closure cannot capture an `ArenaSpan` declared with `let` when the arena is a `var`, and the right side of `&&` and
`||` is a closure (Measured, Swift 6.2.3, 6.2.4 and 6.4.3: "lifetime-dependent value escapes its scope"; declared with
`var` it compiles). Declare the span with `var`, or read the values into locals first:

```swift
let first = numbers[0], last = flags[15]
if first == 42 && last == 1 { /* ... */ }
```

## Where the arena lives

- **A local variable (or a parameter whose argument is a local).** The compiler checks everything: `reset()` while a
  span is alive does not compile, and no other task can reach the arena, also across an `await`.
- **A stored property of an actor, or a global or static variable.** Spans work. A `reset()` or a replacement of the
  arena while a span is alive, for example by another call to the same actor during an `await`, stops the program
  instead of letting the span read another allocation's bytes (since 0.4.0; before, it did not stop). Rules on top:
  - never pass the stored arena (or pool) to an `async` function, and never call an `async` method of your own on it.
    If that function holds no span and another call replaces the arena during its `await`, it uses freed memory. Only
    a compiler change can close that (docs/SAFETY.md, "Open issue in the current Swift compiler");
  - do not hold an `ArenaSpan` across an `await` unless no other call can reset or replace the arena meanwhile;
  - do not count on the trap as control flow: it ends the process and cannot be caught. `arena.liveSpanCount` tells
    whether a `reset()` would trap; better, design the actor so that it cannot happen, with the pattern below.
- A stored property of a class: the compiler refuses to hand out a span ("escapes its scope").

For an actor, the safest shape takes the arena out into a local for the work and puts it back. A call that arrives
while the arena is out (during an `await` of another call) finds `nil` and must not wait for the arena or crash: here
it throws `busy`, and the caller decides (retry, queue, or a second arena). A `defer` that puts the arena back does
not compile ("missing reinitialization of closure capture"), hence the explicit error handling. The test
`takeOutPatternFromUsage` runs this code (Measured on macOS, Swift 6.2.3, and in the Linux checks).

<!-- compile -->
```swift
import Terasering

enum EncoderError: Error { case busy, arena(ArenaError) }

actor Encoder {
    var arena: Arena? = try! Arena(capacity: 4096)

    func encode(count: Int) async throws(EncoderError) -> UInt8 {
        guard var local = arena.take() else { throw .busy }   // another call has it out
        var result: UInt8 = 0
        var failure: ArenaError? = nil
        do throws(ArenaError) {
            var span = try local.allocate(UInt8.self, count: count)
            span[0] = 7
            await Task.yield()             // a suspension: other calls may run, none can reach `local`
            result = span[0]
        } catch { failure = error }
        local.reset()
        arena = consume local              // put back, also after an error
        if let failure { throw .arena(failure) }
        return result
    }
}
```

The arena is a local while it is in use, so the compiler checks every borrow of it, also across the `await`; the
actor's property holds `nil` meanwhile, so another call can neither reset nor replace the arena under a live span.
Unsafe mode works anywhere, under your own rules.

## Build settings that the guarantees need

Build the code that uses Terasering in Swift 6 language mode, and do not write `@preconcurrency import Terasering`.
Swift 5 mode, or that import, lets two threads share an arena without an error, and then allocations can overlap
(docs/SAFETY.md, "Conditions for the guarantees").

- Swift 5 mode: refused by the compiler since 0.5.1 ("'Arena' is unavailable in Swift: Terasering needs Swift 6
  language mode").
- The import: add the package's command plugin to CI. It checks every Swift file of your package:

```sh
swift package terasering-check
```

It prints `terasering-check: PASS` or one error per import, with file and line, and then fails.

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

## Changed in 0.5.1

- Code in Swift 5 language mode no longer compiles against `Arena`, `Pool` and `ArenaSpan` (it never had the
  guarantees). Swift 6 mode code is not affected.
- New command plugin: `swift package terasering-check` fails on `@preconcurrency import Terasering` (see "Build
  settings that the guarantees need").

## Changed in 0.5.0

- Swift 6.4 or newer is required. Older toolchains refuse the package.
- `InlineArray` is `FullyInhabited` through the library when its element is. Remove a conformance you wrote yourself;
  the compiler reports it as redundant.
- An `InlineArray` of 4 GiB or more is refused by `allocate` with `invalidArgument`.
- The live-span checks and the `ArenaSpan` index checks also stop the program in a build with `-Ounchecked`.

## Changed in 0.4.0

- `allocate(_:count:)` and `allocateBytes(byteCount:alignment:)` return `ArenaSpan<Element>` instead of
  `MutableSpan<Element>`. Reading by subscript and `count` work as before; writing by subscript needs `var` (as it
  did). Other `MutableSpan` and `Span` members (`withUnsafeBufferPointer`, `update`, `extracting` and so on) are
  reached through `span.mutableSpan` (needs `var`) or `span.span`. A closure cannot capture an `ArenaSpan` declared
  with `let` when the arena is a `var` (see "ArenaSpan" above).
- `reset()` and the end of an arena's life trap while an `ArenaSpan` from it is alive (only reachable where the
  compiler cannot see it: actors and globals). `liveSpanCount` is new.
- The names deprecated in 0.3.0 are removed, and so is `ScopeGuard` (table below).

## Renamed in 0.3.0

In 0.3.0 the 0.2.0 names compiled with a deprecation warning. They are removed in 0.4.0.

| 0.2.0 | 0.3.0 |
| :-- | :-- |
| `arena.alloc(size:align:)` | `arena.allocateOffset(byteCount:alignment:)` |
| `arena.allocateBytes(size:align:)` | `arena.allocateBytes(byteCount:alignment:)` |
| `AnyBitPattern` | `FullyInhabited` |
| `pool.set(h, v)` | `pool.set(h, to: v)` |
| `pool.unsafeGet(index:)` | `pool.unsafeGet(at:)` |
| `pool.unsafeSet(index:_:)` | `pool.unsafeSet(at:to:)` |
| `PoolHandle` | `PoolHandle<Element>` (or `Pool<Element>.Handle`); no compatibility name, the type changed |
| `ScopeGuard` | deprecated in 0.3.0, removed in 0.4.0: use `defer`, or copy the 20 lines of 0.3.0 into your project (Apache-2.0) |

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
