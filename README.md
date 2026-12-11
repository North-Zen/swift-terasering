<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-white.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/logo-dark.png">
    <img src="docs/assets/logo-dark.png" alt="Terasering: arena and pool allocators" width="420">
  </picture>
</h1>

Status: experimental (0.x). The API may still change in a minor version; see [docs/STABILITY.md](docs/STABILITY.md).

Terasering is a small library for hot paths that need allocation without reference counting, with typed errors and
release at a known point, and with evidence you can re-run. It has two allocators: a bump arena and a typed pool with
generational handles. This repository is the Swift implementation. The language-neutral
specification is [SPEC.md](SPEC.md), and the conformance vectors are in [vectors/](vectors/).

It is not a replacement for `Array` or for classes. It is for loops where short-lived memory is requested again and
again and the optimizer cannot remove the allocation (see "How it compares" below).

- `Arena`: one block and a cursor. Safe mode hands out `ArenaSpan`s (`allocate(_:count:)`, `allocateBytes(byteCount:alignment:)`); unsafe mode hands out offsets (`allocateOffset(byteCount:alignment:)`). `reset()` rewinds.
- `Pool<Element>`: fixed capacity, typed handles of `(index, generation)`, LIFO free list, O(1) operations.
- Both are noncopyable values that own their block and release it exactly once when they end.
- The library target has no dependencies and does not import Foundation.

## Two modes

**Safe mode** (the default way to use `Arena`). `arena.allocate(UInt64.self, count: 4)` returns an `ArenaSpan`: a
noncopyable view of 4 values that borrows the arena, with checked indices. A span cannot be used after `reset()` and
cannot outlive the arena. Two layers enforce that:
- **The compiler**, where it can see it (an arena in a local variable, or a parameter whose argument is a local).
  Measured by
  `scripts/check-safety-compile.sh`, it rejects `reset()` while a span is alive, rejects returning a span from a
  function, and rejects keeping a borrowed `MutableSpan` past its `ArenaSpan`.
- **A run-time check** for an arena stored in an actor or a global (Measured: the `trap-*` checks and the tests
  `reentrantResetStops` and `reentrantReplacementStops`). The arena's block counts the spans that are alive;
  `reset()` and the end of the arena's life stop the program (a trap) while the count is not 0. This covers another
  call that runs during an `await` while a span is alive: the compiler accepts that code, and
  before 0.4.0 the span then read another allocation's bytes (found 2026-12-11 by using the library in an actor based
  gateway; [docs/RESULTS.md](docs/RESULTS.md) section 12). The checks `trap-actor-reentrancy` and
  `trap-global-reentrancy` show that it now stops.

The compiler also:
- accepts several spans alive at the same time,
- refuses a span from an arena stored in a class property,
- rejects element types that have invalid bit patterns (`Bool`, enums, pointers), because the memory is not initialized and safe code can read it: typed allocation takes only `FullyInhabited` types (integers and floating point numbers, and your own types that you conform to it, which is a promise the compiler cannot check; never an `InlineArray` of 4 GiB or more, whose size Swift computes wrongly, see `known-hole-huge-inline-array`),
- rejects using an `Arena` or a `Pool` after it was moved into a concurrent task (so one cannot be shared), and accepts the move itself,
- rejects giving a `Pool<Int>` handle to a `Pool<Float>`.

**Conditions for the guarantees.** Safe mode's promises hold for client code built in Swift 6 language mode (the
default for a package with `swift-tools-version: 6.0` or later) that does not write `@preconcurrency import
Terasering`. Either one switches off the compiler's refusal to share an `Arena` between threads (an error becomes a
warning, or nothing), and two threads then allocate from the same cursor and update the same live-span count without
synchronization: allocations overlap and the trap can be missed (Measured, Swift 6.2.4 and 6.4.3: 75 to 1959 spans per
run saw another thread's writes; on 6.4.3 not even `.treatAllWarnings(as: .error)` turns the warning back into an
error). Check it in CI, for example `! grep -rn "@preconcurrency import Terasering" Sources`. The check
`known-hole-preconcurrency-import` records the case. Making the cursor and the count atomic would close it at a cost on
every allocation; that is not done (Assessment: it would trade the main purpose of the library for code that opted out
of the compiler's checks).

**Known hole in Swift itself (Measured, Swift 6.2.4 and 6.4.3).** An actor (or a global actor) that passes its stored
`Arena` or `Pool` as an argument to an `async` function, and replaces or destroys it in another call while that
function waits, makes the function use freed memory. This is not specific to Terasering: the same happens with any
noncopyable type that owns memory, with no library involved (Measured; docs/RESULTS.md, section 12). Swift checks
conflicting accesses at run time per task, so the second task does not see the first task's borrow. A library cannot
count borrows, so it cannot close this (Assessment: Swift has no hook where a borrow starts or ends). **Rule: never pass an arena or a pool that an actor or a global stores to an
`async` function, and never call an `async` method of your own on it.** Call its methods inside the actor's own synchronous code, or take it out into a local first
(docs/USAGE.md). `scripts/compile-checks/known-hole-borrowed-*` record the case; they fail once the compiler starts
refusing it.

The run-time checks are `precondition`s: a build with `-Ounchecked` removes them, and with them the protection above
and the index checks. Span indices are checked. Cost (Measured, [docs/RESULTS.md](docs/RESULTS.md) section 12, aarch64
Linux): no reference counting and no allocation in the loops. In a loop that only allocates from the arena and resets
it every iteration: safe mode 0.84 ns per iteration, unsafe mode 0.99 ns; unsafe mode pays about 0.16 ns per `reset()`
for the live-span check (0.83 ns without it). Differences of this size in that benchmark also move with how the
optimizer arranges the loop, so read them as "about 1 ns either way", not as a ranking. It is not zero extra work:
each span access checks its index, and each span updates a count when it starts and ends.

The library compiles without warnings under the compiler's strict memory safety mode, and its unsafe functions are
marked `@unsafe`. Measured by `scripts/check-safety-compile.sh`: code built with strict memory safety uses safe mode
without any `unsafe` marker, and is refused when it calls an unsafe function without one.

**Unsafe mode.** `allocateOffset(byteCount:alignment:)` returns an offset and `unsafePointer(at:)` turns it into an
address. The offset is checked only by a debug assertion. An offset used after `reset`, or outside the block, is the
caller's error. `Pool.unsafeGet(at:)` and `unsafeSet(at:to:)` skip the occupancy and generation checks.

`Pool` has one mode: its checked API returns values, never pointers, so a stale or invalid handle is an error, not a
memory access.

## How it compares

Measured on one machine ([docs/RESULTS.md](docs/RESULTS.md), section 10): two loops, each written several ways, each
way checked to really allocate on every iteration, or not to, as its row says.

Loop 1: two short-lived scratch buffers per iteration, written, read, then released.

| Written with | Time per iteration |
| :-- | --: |
| `Arena`, unsafe mode | 0.82 ns |
| `Arena`, safe mode | 0.98 ns |
| `UnsafeMutablePointer.allocate` and `deallocate` | 21.8 ns |
| two small `Array` values | 71.0 ns |
| two class instances that outlive the iteration | 127.6 ns |

Loop 2: two values stored, read and freed per iteration, addressed by handles.

| Written with | Time per iteration |
| :-- | --: |
| `Pool`, with generation checks | 2.48 ns |
| a hand-written array with a free stack, unchecked | 3.00 ns |
| two class instances that outlive the iteration | 127.6 ns |

Class instances that do not leave the loop were removed completely by the optimizer (0.02 ns, no allocation at all). If
your allocations can be optimized away like that, you do not need this library. These numbers come from small
synthetic loops on one virtual machine, on AC power with Low Power Mode off; they are not a general speed claim.

Other packages exist. The closest one I found is `core-swift`, a larger library that includes a bump `Arena` and a
`GenerationalPool`. [docs/COMPARISON.md](docs/COMPARISON.md) compares the two (Measured on two loops, same session,
Swift 6.4.3; the comparison program is not in this repository, see that page): Terasering was 6.5 times faster in safe mode (7.4 times in unsafe mode) for the scratch loop and 2.2 times
faster for the pool loop (an earlier session gave 4.7, 6.2 and 2.2; the core-swift scratch times varied from run to run). core-swift offers many more features, and it is under a source-available license that does
not allow publishing modified versions or building a competing library, while Terasering is Apache-2.0. A web search
on 2026-12-11 also found the Swift syntax library's internal bump allocator and a registry listing for another
package that I could not verify. The same search found no arena or pool in the standard library or in
`swift-collections`, which is not proof that there is none.

## What it does not provide

- Zeroing or initialization of memory. `Arena` memory is whatever the block contained.
- Destruction of elements. `Pool<Element>` requires `BitwiseCopyable`: plain bytes, no references.
- Protection against using an arena offset after `reset` (unsafe mode only; safe mode spans are protected by the compiler).
- Locking. `Arena` and `Pool` have no synchronization. They are not `Sendable`, so the compiler stops you from sharing one between concurrent tasks, but nothing makes concurrent access to a shared one safe.
- Growth. Capacity is fixed at creation.
- Generation wrap: a pool handle can name another value only after the 32-bit generation of its slot wraps,
  after 4294967296 frees of that single slot.

## Evidence

Measured results with toolchain versions and commands are in [docs/RESULTS.md](docs/RESULTS.md), including the audit
of 2026-12-11 (mutation testing, a 15 minute fuzz run, an API comparison against the previous release). Nothing is
claimed beyond what is recorded there.

## Tests

`./scripts/test.sh` (adds the Testing framework path when only the Command Line Tools are installed).
The conformance test runs every case in `vectors/`.

Requires Swift 6.2 or newer. Platforms: macOS 15 or newer and Linux are tested (Linux x86_64 and aarch64, macOS arm64); iOS, tvOS, watchOS, visionOS, Android, WASI and 32-bit targets are not built or tested; Windows is not supported (no aligned allocation function is wired up). Safe mode needs the compiler's lifetime dependency feature, which is still experimental in Swift 6.2; the package enables it for its own target, and code that only calls the library does not need to enable anything (Measured: `scripts/check-safety-compile.sh` builds consumers without the flag). See [docs/STABILITY.md](docs/STABILITY.md). Measured: tests, the sanitizer run, the compile checks and the zero reference counting check pass on Linux with Swift 6.2 and 6.4.3 (aarch64 locally, x86_64 in CI), and tests pass on macOS with Swift 6.2. Usage is in [docs/USAGE.md](docs/USAGE.md),
changes are in [CHANGELOG.md](CHANGELOG.md), and contributions are described in [CONTRIBUTING.md](CONTRIBUTING.md).

## Installation

```swift
.package(url: "https://github.com/North-Zen/swift-terasering.git", from: "0.3.0"),
// then, in a target:
.product(name: "Terasering", package: "swift-terasering"),
```

## License

Apache License 2.0. See [LICENSE](LICENSE). Version 0.1.0 (commit `41eed5b`; its tag was removed) was published
under the MIT license; later versions are under Apache-2.0.
