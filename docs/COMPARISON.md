# Comparison with core-swift

Labels: Measured (run here, output seen; for the feature table, read from the other library's README, license or code at
the commit below), Assessment (my judgment), Hypothesis (a guess not checked). Date: 2026-12-11. The other library is `core-swift` at commit `a7130ba` (2026-12-10). I read its README, its
license, and the public API and implementation of its `Arena` and `GenerationalPool`. I did not read its tests, its own
benchmarks or its other modules, and I did not check its performance claims. It was cloned and built only inside a
container.

This comparison exists because the question "why use this when something similar already exists" deserves an answer
that can be checked. The author of Terasering wrote the benchmark harness, so read the numbers with that in mind.

## What I could not compare

- `swift-primitives/swift-memory-allocation-primitives`: a package registry listing describes an `Arena` and a `Pool`
  there, but the repository could not be cloned, and a page I tried first (`swift-molecules/swift-memory-allocation`)
  returned 404. Its content is unverified, so it is not compared.
- A package with a similar name by another author is, according to its listing, a memory observability tool and not an
  allocator. Not checked further.

## Features (Measured: read from the source at the commit above)

| | Terasering | core-swift |
| :-- | :-- | :-- |
| License | Apache License 2.0 | "Source-Available Read-Only License 2.0": you may use the unmodified library as a dependency, including commercially; you may not publish modified versions or use it to build a competing library |
| Minimum Swift | 6.2 | `swift-tools-version: 6.4` |
| Structure | one small target, no dependencies, only Swift code | a large library (memory, collections, JSON, files and more) with a target written in another language; the memory types are a few of its parts |
| Arena allocation result | `ArenaSpan` since 0.4.0, `MutableSpan` before (safe mode), or an offset (unsafe mode) | `UnsafeMutableBufferPointer?` |
| Element types for typed allocation | uninitialized: `FullyInhabited` only (integers, floating point; `Bool`, enums and pointers are rejected because the memory is uninitialized); since 0.5.4, initialized with `allocate(repeating:count:)`: `ArenaElement` types (`Bool`, `Optional`, `InlineArray`, enums that opt in), so their memory is never read before it is written | any `BitwiseCopyable` type, so an uninitialized `Bool` or enum can be read |
| Arena used after `reset` | safe mode: a compile error (checked, `scripts/check-safety-compile.sh`) | possible: the result is a raw buffer pointer |
| Arena failure | typed errors: `invalidArgument`, `outOfMemory`, `full` | `nil` when full; a `precondition` stops the program on a bad alignment |
| Pool growth | fixed capacity, no allocation after creation | grows by appending to an `Array` when no slot is free (the bounded and inline variants do not grow) |
| Pool results | typed errors: `invalidHandle`, `stale`, `full` | `Optional`: a stale handle and an invalid handle both give `nil` |
| Generations | 32 bit, wrap documented | 32 bit, wrap skips 0 |
| Extra features | since 0.5.5: a growing arena (`ChainedArena`), arenas and pools over caller memory, Embedded Swift builds; since 0.5.4: initialized allocation, `ArenaBank` | arena `rewind` and temporary scopes, virtual memory reservation, buffer arenas, bounded and inline pools, Embedded Swift support |
| Specification and vectors | `SPEC.md` and 33 conformance cases | none that I looked for |

## Speed (Measured)

Same session, one container: `swift:6.4.3` (Swift 6.4.3), Linux aarch64 in the Podman VM, release build, 100000000
iterations, 3 runs per variant, interleaved. The Mac was on AC power with Low Power Mode off. Both libraries ran in one
binary. Each variant prints a checksum that must equal the formula, and the `malloc` counting shim
(`tools/malloc-count`) showed no allocation per iteration for any of them (counts at 1 and 100000 iterations differ by
at most 33, which is start-up noise, not 100000).

| Work per iteration | Terasering | core-swift | core-swift / Terasering |
| :-- | --: | --: | --: |
| two scratch buffers from an arena, write, read, reset (safe mode) | 0.0954 s, 0.95 ns | 0.620 s, 6.20 ns | 6.5 |
| the same (unsafe mode) | 0.0836 s, 0.84 ns | 0.620 s, 6.20 ns | 7.4 |
| two values in a pool, set, get, free both | 0.2490 s, 2.49 ns | 0.556 s, 5.56 ns | 2.2 |

Runs (s): Terasering safe 0.0953, 0.0954, 0.0956; unsafe 0.0834, 0.0836, 0.0839; pool 0.2489, 0.2493, 0.2488;
core-swift arena 0.6318, 0.6908, 0.5374; pool 0.5568, 0.5558, 0.5557.

This is the second session; it ran on the 0.2.0 tree, with `AnyBitPattern` (renamed `FullyInhabited` in 0.3.0, same code). The first session (the 3 runs before) gave
Terasering 1.10, 0.84 and 2.52 ns and core-swift 5.17 and 5.64 ns, so ratios of 4.7, 6.2 and 2.2. The core-swift scratch
time varied from 0.49 s to 0.69 s across the six runs, so read the scratch ratio as "about 5 to 7 times", not as a
precise figure. The pool ratio was stable.

The comparison harness calls only the public API of each library. The core-swift side uses `Arena(capacity:)` with
`allocate(_:count:)` and `GenerationalPool(initialCapacity:)` with `insert`, subscript and `remove`, with the package's own
default build settings. It is not published in this repository: it was written against the other library, whose
license does not allow publishing modified versions; whether it may be published is an open question. So these numbers cannot be
re-run from this repository alone, unlike the rest of docs/RESULTS.md. The program and its full output are kept in the
author's private research repository.

## Limits of these numbers

- Two small synthetic loops, one machine, one virtual machine, one toolchain version for both libraries. They are not a
  general speed claim.
- Someone who knows core-swift well might use it in a faster way (for example `BufferArena`, or the bounded pool). I did
  not measure those types.
- I did not look into why core-swift is slower here. It calls into its non-Swift target for arena allocation and keeps slots in an
  `Array` of optional values; whether that explains the numbers is a Hypothesis, not something I checked.
- A different loop (for example one where allocation is rare) may show a much smaller difference.

## What this says (Assessment)

Terasering has advantages in these areas: speed in the two loops above, a compile-time guarantee against using arena
memory after a reset, typed errors that tell the caller what went wrong, no allocation after creation (`Arena` and `Pool`; `ChainedArena` allocates when it grows), a permissive
license, a lower minimum Swift version, a small footprint, and a specification with conformance vectors.

core-swift has advantages in other areas: more features (rewind, scopes, virtual memory, bounded and inline pools),
and it is part of a larger library, so adopting it gives you more than allocators. It is also more mature in the sense
of scope, though I did not assess its quality.

A reasonable choice: use Terasering if you want only these two allocators, need a permissive license, want the
compile-time protection or typed errors, or care about the cost of the two loops above. Use core-swift if you need its
extra features or already depend on it. Terasering's own limits are in [STABILITY.md](STABILITY.md).
