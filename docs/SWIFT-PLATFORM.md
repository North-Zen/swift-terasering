# Swift itself, and where Terasering fits

Terasering is built on Swift's ownership work (`~Copyable`, `~Escapable`, `Span`, lifetime dependencies) and would
not exist without it. It is a small addition for one narrow need, not an alternative to the standard library: when
Swift offers a tool that fits, use that tool. When we find a compiler problem, we report it to the Swift project with
a reproduction that uses no library code.

What the Swift toolchain offers for memory control, what it has decided not to offer, and what that means for this
library. Labels: Measured (run here), Assessment (judgment), Hypothesis (not checked). Sources were read on
2026-12-12; Swift Evolution moves, so check a status before relying on it.

## Built into Swift 6.4

- **SE-0524, `withTemporaryAllocation` with `OutputSpan`** (status "Implemented (Swift 6.4)"). Scoped temporary memory,
  often on the stack, released when the closure returns. For one scratch buffer inside one scope, this is the first
  thing to try, before this library (Measured: about 2.3 times faster than the arena on the scratch loop, RESULTS.md
  section 15).
  ```swift
  func withTemporaryAllocation<T: ~Copyable, R: ~Copyable, E: Error>(
      of type: T.Type, capacity: Int, _ body: (inout OutputSpan<T>) throws(E) -> R) throws(E) -> R
  ```
- **SE-0527, `RigidArray` and `UniqueArray`** (status "Implemented (Swift 6.4)", module `Containers`). Noncopyable
  arrays, fixed capacity or growing, each backed by one heap allocation.
- The ownership features Terasering itself is built on: `~Copyable`, `~Escapable`, `Span`, `MutableSpan`,
  `InlineArray`, lifetime dependencies and strict memory safety.

## Allocators and memory safety

SE-0527 considered a generic `Allocator` parameter for its containers and chose not to add one, among other reasons
because "allocators traffic in unsafe pointers -- they would be a very prominent plot hole in Swift's memory safety
story." No allocator work is listed in its future directions, and no arena pitch was found on the Swift Forums in 2026.

Terasering follows the same priority: safe mode hands out `ArenaSpan` views that the compiler checks, not pointers
([SAFETY.md](SAFETY.md)). Unsafe mode exists, is marked `@unsafe`, and is opt in.

## When to use which

| Need | First choice |
| :-- | :-- |
| One temporary buffer inside one scope | `withTemporaryAllocation` (SE-0524) |
| A noncopyable array that one owner keeps | `RigidArray` or `UniqueArray` (SE-0527) |
| A reused buffer in a loop | `Array` with `removeAll(keepingCapacity: true)` |
| Many short-lived values per iteration or request, released together, within a fixed memory budget | `Arena` |
| Values addressed by handles that must detect use after free | `Pool` |

Measured on the scratch loop ([RESULTS.md](RESULTS.md), section 15): `withTemporaryAllocation` 0.36 ns per
iteration, the arena 0.82 ns, a reused `Array` 15.5 ns, none of them allocating per iteration. In the one real service
measured so far, a reused array was faster than the arena (section 12). [CHOOSING.md](CHOOSING.md) goes through the
choice step by step.

## If Swift adds an arena

Assessment: unlikely in the standard library within a few years, given the allocator decision above. If it happens,
that is a good outcome: Terasering will be compared with it under the same benchmarks and checks, and then either
build on it or recommend it with a migration guide. Public APIs stay close to `Span` and `MutableSpan` so that such a move is a type change.

What code against Terasering already has in common with the standard library (Measured, compile check
`ok-standard-span-views`): code that reads and writes arena memory through `ArenaSpan.span` and `mutableSpan` takes
the standard `Span` and `MutableSpan` types, and the same functions run unchanged on an `Array`'s views. Only the
lines that create the arena and allocate from it name Terasering types.

### What would be compared

Each item is run on the same machine and toolchain for both, and recorded in [RESULTS.md](RESULTS.md):

1. **Benchmarks.** The scratch loop and the handle loop of `Bench/` (`scripts/bench-linux.sh`), with a variant
   written against the new type added next to the existing ones. Its validity step first: the new variant must show no
   allocation per iteration, and the baselines must still allocate (`scripts/optimizer-watch.sh`). Then the time, same
   rounds and iteration count as [RESULTS.md](RESULTS.md) section 15. If a real service is available, the per request
   count and time of [MEASURING.md](MEASURING.md) as well.
2. **Hot path proof.** The new type's allocation loop under `scripts/check-zero-arc.sh`: no reference counting and no
   allocation in the loop.
3. **Compile checks.** Each `fail-*`, `trap-*` and `known-hole-*` check in `scripts/compile-checks/`, rewritten for
   the new type, to see which misuse it refuses at compile time, which it stops at run time, and which it lets through.
4. **The guarantees in [SAFETY.md](SAFETY.md)**, one by one:
   - a view cannot be used after a reset and cannot outlive its arena, for an arena in a local, an actor or a global
     (the case the run-time live-span count covers);
   - element types with invalid bit patterns are refused, and uninitialized memory cannot be read as such a type;
   - an arena cannot be shared between threads, and moving it into a task is accepted;
   - what happens in Swift 5 language mode and with `@preconcurrency import`;
   - indices are checked, also under `-Ounchecked`;
   - a fixed capacity with a typed error when it is used up, and no allocation after creation.
5. **Fit.** The patterns of [USAGE.md](USAGE.md) (an arena across an `await`, the take-out pattern in an actor) and
   the minimum Swift version and platforms each one needs.

### The two outcomes

- **Build on it.** If the new type meets the guarantees but lacks something Terasering users rely on (for example
  the `Pool`, the typed `full` error, or the run-time check for actor storage), Terasering keeps its public API and
  uses the new type underneath, in a patch or minor release with no breaking change. The comparison is published
  with the release.
- **Recommend it.** If the new type covers what Terasering users need, the docs say so first ([CHOOSING.md](CHOOSING.md)
  and this page), and a migration guide shows each Terasering call next to its replacement. Code that works through
  `span` and `mutableSpan` keeps its functions and changes only where the memory comes from. Terasering would
  stay available for existing users and keep getting fixes.

Which outcome applies is the owner's decision, made on the measured comparison (Assessment).

## Embedded and 32-bit

Not built or tested (see [TESTING.md](TESTING.md)). Known questions, all Hypothesis:
- the arena takes its block from `posix_memalign`, which a bare metal target may not have; an initializer that takes
  a caller provided region would remove every allocation from the library;
- some sizes and offsets assume a 64-bit target;
- the tests use Swift Testing, which Embedded Swift does not provide.

## Sources

- [SE-0527: RigidArray and UniqueArray](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0527-rigidarray-uniquearray.md)
- [SE-0527 review](https://forums.swift.org/t/se-0527-rigidarray-and-uniquearray/85985) and
  [acceptance](https://forums.swift.org/t/accepted-with-modifications-se-0527-uniquearray/87282)
- [SE-0524: withTemporaryAllocation using OutputSpan](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0524-span-temporary-allocation.md)
- [Are custom allocators possible in Swift?](https://forums.swift.org/t/are-custom-allocators-possible-in-swift/10797)
