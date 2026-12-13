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

## Initialized memory: Bool, enums and optionals

Two methods write every value before they return the span, so no uninitialized byte is ever read. They cost time in
proportion to the size, and only callers of these two methods pay it; `allocate(_:count:)` stays as it is.

- `allocate(repeating: value, count: n)` sets all `n` values to `value`. The type may have invalid bit patterns
  (`Bool`, an enum, an optional, a struct of such values) and must conform to `ArenaElement`. The library conforms
  `Bool`, the integer and floating point types, `Optional` and `InlineArray` (when their element conforms). A type of
  your own needs one line.
- `allocateZeroed(T.self, count: n)` sets all bytes to zero. It takes `FullyInhabited` types only: all zero bits are a
  valid integer or floating point value, but not a valid value of every type (a non-optional pointer is never null),
  so there is no zeroed variant for `Bool` or enums; use `allocate(repeating: false, count:)` instead.

<!-- compile -->
```swift
import Terasering

enum Direction { case north, east, south, west }
extension Direction: ArenaElement {}   // your promise: no InlineArray of 4 GiB or more inside

var arena = try Arena(capacity: 1024)
do {
    var visited = try arena.allocate(repeating: false, count: 64)        // ArenaValues<Bool>, all false
    var heading = try arena.allocate(repeating: Direction.north, count: 64)
    var parent = try arena.allocate(repeating: Int32?.none, count: 64)   // all nil
    let distance = try arena.allocateZeroed(UInt32.self, count: 64)      // ArenaSpan<UInt32>, all 0
    visited[5] = true
    heading[5] = .east
    parent[5] = 4
    print(visited[5], heading[5], parent[5] ?? -1, distance[5])           // true east 4 0
}
arena.reset()
```

Uninitialized allocation does not change: `allocate(Bool.self, count:)` and `allocate(Direction.self, count:)` are
still refused by the compiler (`fail-allocate-bool`, `fail-allocate-uninitialized-enum-still-refused`).

**Why a protocol and not every `BitwiseCopyable` type.** The current Swift compiler computes the size of an
`InlineArray` of 4 GiB or more modulo 2^32, and also the size of a type that contains one: an optional or a tuple of
it is `BitwiseCopyable` and has a size of 1 (Measured, Swift 6.4.3), while its `nil` value can be made without
touching the array. A region of that size would let safe code write past it. No generic code can tell such a size
from a right one, so the arena takes `ArenaElement` types only: the library's own conformances check their sizes
(`ok-huge-inline-array-refused-initialized`), a tuple cannot conform (`fail-allocate-repeating-tuple-with-huge-array`),
and a conformance of your own is the promise above.

**One case no check can see.** An `InlineArray` whose count is 2^32 or more is, at run time, the same type as the one
whose count is that count modulo 2^32 (Measured, Swift 6.4.3: `InlineArray<4294967297, UInt8>` passed to a generic
function is `InlineArray<1, UInt8>`). Where `allocate` is not specialized for the type, which in a debug build is
always, it sees the small type and hands out its size. This holds for `allocate(_:count:)` as well, since 0.5.0
(`known-hole-inline-array-count-of-2-to-the-32`). Never use an `InlineArray` with a count of 2^32 or more.

**Span types.** A span of `Bool` is an `ArenaValues<Bool>`. `ArenaSpan<Element>` is now a type alias of
`ArenaValues<Element>` for `FullyInhabited` elements, so code that names `ArenaSpan<T>` keeps compiling and keeps its
meaning (`ok-arena-span-source-compatible`); `ArenaSpan<Int>` and `ArenaValues<Int>` are the same type. Everything in
the next section applies to both names.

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

## Several tasks or threads: one arena each, from an `ArenaBank`

An `Arena` has no lock, and must not get one: its speed comes from having a single owner. Work that runs in several
tasks or threads at once therefore gives each of them an arena of its own. `ArenaBank` (since 0.5.4) keeps
spare arenas and hands them out that way: it moves an arena out to one caller, and the caller moves it back. It never
lends one, so no other task can reach an arena while it is out, and the compiler checks every span from it as it
does for a local, also across an `await`.

<!-- compile -->
```swift
import Terasering

// 4 arenas of 64 KiB are created now; when all 4 are out, a new one is created (pass `limit:` to refuse instead).
let bank = try ArenaBank(arenaCapacity: 64 * 1024, spares: 4)

func checksum(_ id: UInt64, _ bank: ArenaBank) async throws(ArenaBankError<ArenaError>) -> UInt64 {
    try await bank.withArena { (arena: inout Arena) async throws(ArenaError) -> UInt64 in
        var values = try arena.allocate(UInt64.self, count: 256)   // this task's arena: nobody else writes here
        for i in values.indices { values[i] = id &+ UInt64(i) }
        await Task.yield()                                         // other tasks run, each with its own arena
        var sum: UInt64 = 0
        for i in values.indices { sum &+= values[i] }
        return sum
    }                                                              // the arena goes back, reset, also after an error
}

func run(_ bank: ArenaBank) async throws -> UInt64 {
    try await withThrowingTaskGroup(of: UInt64.self) { group in
        for id in 0..<16 { group.addTask { try await checksum(UInt64(id), bank) } }
        return try await group.reduce(0, &+)
    }
}
_ = try await run(bank)
```

- `withArena` takes an arena, runs the closure with it as an `inout` local, and gives it back afterwards, also when
  the closure throws. The closure cannot keep a span (the result must be a value that can escape) and cannot hand the
  arena to another task (an escaping closure cannot capture it). Its `async` form runs the closure in the caller's
  isolation, so an actor's method can use it and still touch the actor's state; the arena stays a local of that call,
  which is the take-out pattern of "Where the arena lives" without the bookkeeping.
- `take()` and `giveBack(_:)` are the two steps on their own, for code that cannot be written as one closure, for
  example a thread that keeps its arena for many jobs. `take()` returns the arena with `sending`, so it can move to
  another task; `giveBack` consumes it, so using it afterwards does not compile.
- `ArenaBank` is a `Sendable` class: share one bank between tasks and threads (store it in a `let`, pass it along).
  A lock guards only its list of spare arenas, for the moment an arena is taken from or put on the list; the arenas
  themselves are never locked.
- Errors: `ArenaBankError.exhausted` when `limit` arenas are out (the bank never waits; retry, queue the work, or
  raise the limit), `.outOfMemory` when a new arena cannot be created, `.body(error)` for an error the closure threw.
- An arena that comes back is reset. It is kept if fewer than `spares` arenas are spare and its capacity is the
  bank's; otherwise its block is released, so more returns than spares do not grow the bank.
- Two arenas used in one closure (for example in one `#expect`) are tied together for the compiler, and giving one
  of them back with `sending` while the other is still used no longer compiles. Read what you need into plain values
  first.

What is not supported:
- One arena shared by several tasks or threads, with or without a bank. It stays refused by the compiler.
- An `ArenaSpan` passed to another task: it belongs to the task whose arena it borrows.
- Waiting for a free arena: `withArena` and `take()` throw `exhausted` at the limit instead.
- An arena from `take()` that is never given back is released when its owner ends, but still counts against `limit`.
  `withArena` cannot lose one. An arena that was not taken from the bank is counted as a return when it is given
  back (keep each arena with its bank).
- A bank for `Pool`. A `Pool` moves between tasks the same way (`sending`), one owner at a time.
- The rule for an arena stored in an actor (never pass it to an `async` function; docs/SAFETY.md, "Open issue in the
  current Swift compiler") still holds for an arena from a bank that you store in an actor. Keep it a local, or use
  `withArena`.

## When the size is not known in advance: `ChainedArena`

An `Arena` keeps the capacity it was created with, as the specification says. When the size of the work is not known
in advance, `ChainedArena` (added after 0.5.4, outside the specification) grows instead: a request that does not fit
in its current block gets a new block, chained to the others. Blocks never move, so every span handed out earlier
stays valid.

<!-- compile -->
```swift
import Terasering

// First block 4 KiB; each new block doubles, up to 64 KiB each; never more than 1 MiB in all.
var tokens = try ChainedArena(blockCapacity: 4096, maximumBlockCapacity: 64 * 1024, maximumCapacity: 1024 * 1024)
for line in 0..<3 {
    do {
        var header = try tokens.allocate(UInt32.self, count: 4)          // an ArenaSpan<UInt32>, as from an Arena
        header[0] = UInt32(line)
        for _ in 0..<100 {
            var chunk = try tokens.allocate(UInt64.self, count: 16)      // 128 bytes: new blocks as needed
            chunk[0] = UInt64(header[0])                                 // `header` is still valid in an older block
        }
        var seen = try tokens.allocate(repeating: false, count: 64)      // Bool, enums, optionals: as on Arena
        seen[3] = true
    }                                                                    // the spans end here
    tokens.reset()                // keeps every block: the next line obtains no new block
}
tokens.reset(keepingCapacity: false)   // releases every block but the first
```

- The same safe-mode methods as `Arena`, with the same element types and the same checks: `allocate(_:count:)`
  (`FullyInhabited`), `allocate(repeating:count:)` (`ArenaElement`), `allocateZeroed(_:count:)` and
  `allocateBytes(byteCount:alignment:)`. They return `ArenaSpan` / `ArenaValues`, borrowed from the chained arena:
  the compiler refuses `reset()` while a span is alive, a span that outlives the arena, and moving the arena while a
  span is alive; where it cannot see that (an arena stored in an actor or a global), `reset()` and the end of the
  arena's life trap, also with `-Ounchecked`.
- Block sizes: the first holds `blockCapacity` bytes; each new one holds twice the one before, up to
  `maximumBlockCapacity` (`nil`, the default, for no cap; pass `blockCapacity` for blocks of one size), and at least
  the request that made it. With `maximumCapacity`, a request that would need more bytes in all throws `full`;
  without it, the system's refusal throws `outOfMemory`. A failed call changes nothing.
- `reset()` keeps every block and starts again from the first; later requests use the kept blocks in order before a
  new one is obtained. `reset(keepingCapacity: false)` releases every block but the first.
- `used` counts the bytes handed out, padding included; the unused end of a block that a request did not fit in is
  not counted. `capacity` is the bytes of all blocks held, and `blockCount` their number.
- Cost: a request that fits in the current block is a plain bump, inlined into the caller; a request that needs
  another block calls a function that is not inlined. Measured timings are in docs/RESULTS.md.

What is not supported:
- Unsafe mode: there is no `allocateOffset` or `unsafePointer(at:)`, because an offset counts from the start of one
  block and a chained arena holds many.
- Giving a block back while the arena lives, other than with `reset(keepingCapacity: false)`.
- Sharing between tasks, as for `Arena`: `ChainedArena` is not `Sendable`, and `ArenaBank` hands out `Arena`s only.

## Without a heap: an arena over your own memory

`Arena(capacity:)` and `Pool(capacity:)` obtain their block with `posix_memalign`. On a target without a heap, or
when the memory must come from a place the program chooses (a static buffer, a region set up by a linker script),
create them over memory you provide instead. The library then obtains no memory at all: `Arena(region:)` and
`Pool(capacity:region:)` (added after 0.5.4) place the header and the data inside the region, and never release it.

<!-- compile -->
```swift
import Terasering

// Memory the program owns: here 512 bytes of temporary (usually stack) memory; on a small target, often a global
// buffer or a region the linker script sets aside.
try withUnsafeTemporaryAllocation(byteCount: 512, alignment: 16) { region in
    // The arena: the start is rounded up to 16, the first 16 bytes hold the header, the rest is capacity.
    var arena = try unsafe Arena(region: UnsafeMutableRawBufferPointer(rebasing: region[0..<256]))
    do {
        var samples = try arena.allocate(Int16.self, count: 64)       // the same ArenaSpan as from Arena(capacity:)
        samples[0] = -1
        var ready = try arena.allocate(repeating: false, count: 8)    // initialized allocation works the same way
        ready[7] = samples[0] < 0
    }
    arena.reset()

    // The pool: Pool.regionByteCount(capacity:) is a size that always fits, whatever the region's start address.
    let size = Pool<UInt32>.regionByteCount(capacity: 16)!          // 223 bytes here (208 + up to 15 of padding)
    precondition(size == 223)
    let poolRegion = UnsafeMutableRawBufferPointer(rebasing: region[256..<256 + size])
    var pool = try unsafe Pool<UInt32>(capacity: 16, region: poolRegion)
    let handle = try pool.allocate(42)
    let value = try pool.get(handle)
    precondition(value == 42)
}   // the arena and the pool end here; the memory is still the program's
```

- Both initializers are `@unsafe`: the region must stay valid until the arena or pool ends, and nothing else may read,
  write or reuse it in that time (in particular, not a second arena or pool). Under strict memory safety the call is
  written `unsafe Arena(region:)`. Everything after creation is the same safe API as before: spans, handles,
  `reset()`, the live-span traps, `full`.
- Alignment is handled for you: the arena's data and the pool's elements start at the first address in the region
  that is a multiple of 16 (or of the element's alignment, if larger, for a pool). Up to 15 bytes at the start may go
  unused.
- `Arena(region:)` throws `invalidArgument` if the region has no address or leaves no data byte after the padding and
  the 16 header bytes; its `capacity` is what is left. `Pool(capacity:region:)` throws `invalidArgument` for a
  capacity outside 1...4294967295, a region with no address, or a region too small for the pool after the padding.
- An `ArenaBank` never keeps an arena over caller memory as a spare: `giveBack` lets it end instead, so the bank
  never hands out memory the caller may have reused.
- `ChainedArena` has no such initializer: it obtains a new block whenever it grows, which is the opposite of a fixed
  region. On a target without a heap, use `Arena(region:)`.
- On a bare metal Embedded Swift target the library builds without a C library module (it declares the two C
  functions it needs itself), and `ArenaBank` is not part of that build. See
  [SWIFT-PLATFORM.md](SWIFT-PLATFORM.md#embedded-and-32-bit) for what was built and run.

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
