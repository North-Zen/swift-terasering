# Choosing a tool, and when not to use Terasering

Terasering is for one narrow need. Most code does not have it, and then a tool that Swift already offers is simpler
and often faster. Go through the steps below in order and stop at the first one that is enough. Labels: Measured (run
here, [RESULTS.md](RESULTS.md)), Assessment (judgment), Hypothesis (not checked).

## 1. Measure first

Count the allocations per request or per iteration, and find where the time goes. On Linux, `tools/malloc-count` is a
preload shim that counts allocation calls; on macOS, `malloc_history` or the Allocations instrument does the same.
[MEASURING.md](MEASURING.md) gives the exact commands.

In the one real service measured so far, an actor based edge gateway, the largest cost was not allocation at all: a
date formatter created on every cycle. Making it once took a cycle from 53.1 µs to 2.36 µs, and from 401 allocations
to 20 (Measured, [RESULTS.md](RESULTS.md) section 12). Fix that kind of cost before you think about an allocator.

## 2. Let the optimizer do it

Values that do not leave a loop are often removed completely: class instances that stay inside the iteration cost
0.03 ns, no allocation at all (Measured, section 15). If the optimizer already does this for your code, you need
nothing else.

## 3. One temporary buffer in one scope: `withTemporaryAllocation`

Swift 6.4 has scoped temporary memory with an `OutputSpan` (SE-0524). In the scratch loop below it is the fastest
option, faster than the arena, with no allocation per iteration (Measured, section 15). Use it when the buffer lives
inside one closure. It has no `async` version, so it cannot hold memory across an `await`. Large capacities may fall
back to the heap (Hypothesis: SE-0524 builds on the stack-allocation optimization of
`withUnsafeTemporaryAllocation`; not measured here).

## 4. A buffer used again and again: reuse an `Array`

Keep the array and call `removeAll(keepingCapacity: true)` instead of making a new one. After the first iteration
nothing is allocated (Measured, section 15). In the scratch loop it costs 15.5 ns per iteration, much slower than the
arena, because every append checks capacity and uniqueness. In the gateway, where the work was encoding bytes, a
reused `[UInt8]` was faster than the arena: 0.26 µs against 0.42 µs per cycle (Measured, section 12). Which one wins
depends on the work, so measure your own.

## 5. Many values released together: `Arena`

An arena fits when several of these hold (Assessment):
- many short-lived values of different types and sizes per request or iteration, all released at one point;
- the memory must stay usable across function calls, or across an `await` with the take-out pattern
  ([USAGE.md](USAGE.md), "Where the arena lives");
- a fixed memory budget, with no allocation after start, and a typed error (`ArenaError.full`) when it is used up;
- no reference counting in the loop, checked by the compiler for misuse ([SAFETY.md](SAFETY.md)).

## 6. Values addressed by handles: `Pool`

A pool fits when code keeps handles to values and must find out when a handle is used after its value was freed.
`Pool` returns `PoolError.stale` for that. It measured 2.53 ns per iteration against 3.03 ns for a hand-written array
with a free stack that cannot detect a stale index (Measured, section 15).

## When not to use Terasering

- The allocation was not measured as a cost (step 1).
- One buffer in one scope: use `withTemporaryAllocation` (step 3).
- A buffer that one loop reuses: an `Array` may be enough (step 4).
- Values that contain references, such as classes, `String` or `Array`: an arena holds only plain bytes, and its
  elements are never destroyed.
- Memory that several threads use at the same time: `Arena` and `Pool` have one owner and no locks.
- Memory that must grow without limit: capacity is fixed at creation.
- Code built in Swift 5 language mode: the library refuses it (since 0.5.1).

## The scratch loop, measured

Per iteration, two small buffers (8 and 16 bytes) are made, written, read and released. Linux aarch64 container on
an Apple M1, Swift 6.4.3, Mac on battery with Low Power Mode off, 100000000 iterations, 7 rounds, mean (Measured,
section 15; every variant checked to allocate, or not, as its row says).

| Written with | Allocations per iteration | Time per iteration |
| :-- | :-- | --: |
| class instances that stay in the loop | none (removed by the optimizer) | 0.03 ns |
| `withTemporaryAllocation` (SE-0524) | none | 0.36 ns |
| `Arena`, safe mode | none | 0.82 ns |
| `Arena`, unsafe mode | none | 0.85 ns |
| reused `Array` (`removeAll(keepingCapacity: true)`) | none after the first | 15.5 ns |
| `UnsafeMutablePointer.allocate` and `deallocate` | 2 | 17.9 ns |
| two new `Array` values | 2 | 74.9 ns |
| class instances that outlive the iteration | 2 | 127.8 ns |

These are small synthetic loops on one machine. They show an order, not a general speed claim, and a real workload
can order them differently, as the gateway did.
