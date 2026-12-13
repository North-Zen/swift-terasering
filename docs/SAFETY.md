# Safety

What safe mode and unsafe mode promise, how that is enforced, the conditions the promises need, and the holes
that are known. Every claim is labeled Measured, Hypothesis or Assessment; the measurements are in
[RESULTS.md](RESULTS.md).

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
  gateway; [RESULTS.md](RESULTS.md) section 12). The checks `trap-actor-reentrancy` and
  `trap-global-reentrancy` show that it now stops.

The compiler also:
- accepts several spans alive at the same time,
- refuses a span from an arena stored in a class property,
- rejects element types that have invalid bit patterns (`Bool`, enums, pointers), because the memory is not initialized and safe code can read it: typed allocation takes only `FullyInhabited` types (integers and floating point numbers, and your own types that you conform to it, which is a promise the compiler cannot check; `InlineArray` conforms through the library, which refuses one of 4 GiB or more because the current compiler computes its size modulo 2^32, see `ok-huge-inline-array-refused`; a struct of your own that contains such an array is not checked),
- rejects using an `Arena` or a `Pool` after it was moved into a concurrent task (so one cannot be shared), and accepts the move itself,
- rejects giving a `Pool<Int>` handle to a `Pool<Float>`.

### Conditions for the guarantees

Safe mode's promises hold for client code built in Swift 6 language mode (the
default for a package with `swift-tools-version: 6.0` or later) that does not write `@preconcurrency import
Terasering`. Either one switches off the compiler's refusal to share an `Arena` between threads (an error becomes a
warning, or nothing), and two threads then allocate from the same cursor and update the same live-span count without
synchronization: allocations overlap and the trap can be missed (Measured, Swift 6.2.4 and 6.4.3: 75 to 1959 spans per
run saw another thread's writes; on 6.4.3 not even `.treatAllWarnings(as: .error)` turns the warning back into an
error). Since 0.5.1 both are covered outside the library code:
- Swift 5 language mode: `Arena`, `Pool` and `ArenaSpan` are unavailable there (`@available(swift, introduced: 6.0)`),
  so such a client does not compile (Measured: `fail-swift-5-language-mode`; without the attribute the same client
  compiled).
- `@preconcurrency import Terasering`: the compiler accepts it and the library cannot see it, so the package ships a
  command plugin. Run `swift package terasering-check` in CI: it fails with the file and line of every such import
  (Measured: `scripts/check-plugin.sh`, on macOS and Linux). `known-hole-preconcurrency-import` records that the
  compiler still accepts the import.
 Making the cursor and the count atomic would close it at a cost on
every allocation; that is not done: measured, it made a safe-mode allocation about 25 times slower (0.83 to 21.0 ns
per iteration, RESULTS.md section 19), more than `malloc` costs.

### Open issue in the current Swift compiler

Reported upstream as swiftlang/swift#95425 (2026-12-13).

Measured, Swift 6.2.4 and 6.4.3. An actor (or a global actor) that passes its stored
`Arena` or `Pool` as an argument to an `async` function, and replaces or destroys it in another call while that
function waits, makes the function use freed memory. This is not specific to Terasering: the same happens with any
noncopyable type that owns memory, with no library involved (Measured; RESULTS.md, section 12). Swift checks
conflicting accesses at run time per task, so the second task does not see the first task's borrow. A library cannot
count borrows, so a fix belongs in the compiler (Assessment: a library sees no point where a borrow starts or
ends). We report such cases to the Swift project with a reproduction that uses no library code. **Rule: never pass an arena or a pool that an actor or a global stores to an
`async` function, and never call an `async` method of your own on it.** Call its methods inside the actor's own synchronous code, or take it out into a local first
([USAGE.md](USAGE.md), "Where the arena lives"). `scripts/compile-checks/known-hole-borrowed-*` record the case; they fail once the compiler starts
refusing it.

The run-time checks (the live-span check and the `ArenaSpan` index checks) stay in a build with `-Ounchecked` since
0.5.0: they call `fatalError` instead of `precondition`, which `-Ounchecked` removes (Measured: the
`trap-ounchecked-*` checks, built with `-Xswiftc -Ounchecked` for every module; with `precondition` instead, the same
programs read past a span and read another allocation's bytes after a `reset()`). The index checks of the standard
`Span` and `MutableSpan` that `span` and `mutableSpan` return are the standard library's own, and `-Ounchecked`
removes those. Span indices are checked. Cost (Measured, [RESULTS.md](RESULTS.md) section 12, aarch64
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

## What it does not provide

- Zeroing or initialization of memory. `Arena` memory is whatever the block contained.
- Destruction of elements. `Pool<Element>` requires `BitwiseCopyable`: plain bytes, no references.
- Protection against using an arena offset after `reset` (unsafe mode only; safe mode spans are protected by the
  compiler, or by a trap where the compiler cannot see it).
- Locking. `Arena` and `Pool` have no synchronization. They are not `Sendable`, so the compiler stops you from sharing one between concurrent tasks, but nothing makes concurrent access to a shared one safe (see "Conditions for the guarantees").
- Growth. Capacity is fixed at creation.
- Generation wrap: a pool handle can name another value only after the 32-bit generation of its slot wraps,
  after 4294967296 frees of that single slot.

## Several tasks or threads (`ArenaBank`)

An `Arena` stays without a lock. Parallel work uses one arena per task, which `ArenaBank` hands out by moving it
(`take()`, `withArena`) and takes back by moving it again (`giveBack(_:)`). Measured, Swift 6.4.3 on macOS
(`scripts/check-safety-compile.sh`, the `*arena-bank*` checks): the compiler refuses using an arena after
`giveBack`, refuses `giveBack` while a span from the arena is alive, refuses returning a span out of `withArena`,
refuses capturing the lent arena in a task, and refuses using a taken arena in two tasks; a program in which 32 tasks
use one bank, each with a span across an `await`, compiles and finds no value changed by another task. Measured, the
tests `stressManyTasks` (64 tasks, 200 rounds each) and `stressManyThreads` (16 threads, 2000 rounds each): no arena
was out twice and no pattern was changed; a bank changed to hand out the same arena twice fails those tests (and the
live-span trap stops it), see the report of the change.

Why `giveBack` cannot trap on its `reset()`: the arena is consumed, and the compiler refuses to consume an arena
while a span borrows it (Measured: `fail-arena-bank-give-back-while-span-alive`). The one way around that is the
open compiler issue above (an arena stored in an actor and borrowed across an `await`), which a bank does not add.

The bank's own list of spare arenas is guarded by a `Mutex` from the toolchain's `Synchronization` module (not a
package dependency). The arenas cross into the lock's closure through an internal wrapper declared
`@unchecked Sendable`, because the compiler cannot follow the move of a noncopyable value into that closure
(Assessment: sound, since an arena is noncopyable and its block is reachable only through it, so a move is a
transfer).
