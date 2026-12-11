# Stability

Labels: Measured (run here, output seen), Assessment (a judgment), Not met (no evidence yet). Date: 2026-12-11.

**Current status: experimental. Version 0.1.x is not stable.** "Stable" in this project means the 1.0.0 tag. Before
1.0.0 the public API may change in any minor version (see [CHANGELOG.md](../CHANGELOG.md)). This page lists what
1.0.0 requires and where each requirement stands. A requirement is only marked met when there is evidence in this
repository that anyone can re-run.

## Criteria for 1.0.0

| # | Requirement | Status | Evidence |
| :-- | :-- | :-- | :-- |
| 1 | Every case in `vectors/` passes | Met (Measured) | `ConformanceTests` runs all 33 cases (16 arena, 17 pool) on every CI run |
| 2 | Behavior matches a simple reference model on random input | Met (Measured) | `ModelTests` (fixed seed) and the coverage guided fuzz target `Fuzz/Fuzz.swift` (section "Fuzzing") |
| 3 | No memory errors or leaks in library code | Met for the paths that are exercised (Measured) | the whole test suite under AddressSanitizer (`scripts/asan-linux.sh`) and the fuzz target, which now drives offsets, byte spans and typed spans. Misuse of unsafe mode (an offset after `reset`, an offset outside the block) is the caller's error and is not tested |
| 4 | No reference counting or allocation in the hot path | Met for the harness loop (Measured) | [RESULTS.md](RESULTS.md); `scripts/check-zero-arc.sh` fails if the counts differ between 1 and 100000 iterations |
| 5 | Builds and passes on the supported toolchains | Partly met | the minimum is Swift 6.2 (lifetime dependencies). Linux: Swift 6.2 and 6.4.3 (CI x86_64, aarch64 locally). macOS: Swift 6.2 only. Swift 6.0 and 6.1 are not supported |
| 6 | The open points in the SPEC are decided | Met | points A1 to A8 of the Swift port notes were decided on 2026-12-11 and applied as SPEC.md revision 1 (revision history at the end of SPEC.md); the 17 proposed vectors are merged |
| 7 | A second, independent implementation agrees with the vectors | Not met | only one implementation exists, so the vectors have not been checked by an independent reader |
| 8 | Used in a real project for a period of time without API changes | Not met | no consumer has reported use yet |
| 9 | Review by someone who did not write the code | Partly met | one independent AI reviewer (a separate model session that was given the source and the specification but not my conclusions, read-only) reviewed `Arena`, `Pool`, `Block` and `ScopeGuard`: it found one real defect (typed spans over uninitialized memory for types with invalid bit patterns, fixed with `AnyBitPattern`) and two doubtful points, both checked (an arena held in a class property: the compiler refuses the span; `Arena` must stay non-`Sendable`: now documented). That is not a human review and not a security audit. No human has reviewed it |
| 10 | Supported platform list is final | Not met | Windows is not supported (the library stops with a clear compile error); whether it stays out of scope for 1.0.0 is the owner's decision |
| 11 | Safe mode keeps its promise: no span use after `reset`, no span returned from a function, no use of an arena or pool after it was moved to a task | Partly met (Measured) | `scripts/check-safety-compile.sh`, 11 snippets, on Swift 6.2 and 6.4.3, built in release mode. The library builds without warnings under strict memory safety (49 expressions marked `unsafe` by the author, `Arena` and `Pool` marked `@safe`, the unsafe functions marked `@unsafe`; code built with strict memory safety uses safe mode with no marker and is refused when it calls an unsafe function without one). The independent AI review (row 9) covered the internal `bindMemory` and `_overrideLifetime` calls and the markers and found the `AnyBitPattern` issue. Not done: a review by a person. Known gap: a user type that conforms to `AnyBitPattern` wrongly breaks the guarantee, and the compiler does not check or flag the conformance |
| 12 | The public API does not depend on an experimental compiler feature | Not met | Measured: the package needs `-enable-experimental-feature Lifetimes` to compile on Swift 6.2.4 and 6.4.3. Callers do not need it. The spelling (`@_lifetime`, `_overrideLifetime`) may change, which would be a source change in the library |

Criteria 7 to 10 and 12 cannot be met by more testing. They need decisions or time from people.

## What the evidence does not cover

- The zero reference counting result (criterion 4) is for the harness loop in `Harness/`, on the compiler versions
  listed in RESULTS.md. It says nothing about other code that calls the library, and a build in which the hot methods
  are not inlined into the caller was measured at about 9 times slower (RESULTS.md, builds A and B).
- There is no locking. `Arena` and `Pool` are not `Sendable`, and the compile checks show that using one again after moving it into a task is rejected. No test runs two threads on one instance, and no sanitizer for data races (ThreadSanitizer) was run. Sharing an instance by some route the compiler does not see (for example through an unsafe pointer the caller made) is not protected.
- Swift 6.2.4 on Linux crashed on one span pattern (reading a `MutableRawSpan` that came from a borrowed noncopyable value). The API avoids that type now (RESULTS.md, section 8), but other span patterns that nobody has tried could hit similar compiler bugs. The span features are experimental in the compiler, and criterion 12 tracks that.
- Safe mode costs about 2 % over unsafe mode in one loop, and the in-block cursor made unsafe mode about 15 % slower than before (RESULTS.md, section 8). The "no overhead" wording applies to allocation, reference counting and locking, not to the index checks.
- The baseline numbers (RESULTS.md, section 9) are from one pair of synthetic loops on one virtual machine on battery power. They show the order of magnitude against `malloc`, `Array` and escaping class instances, not a general speed claim. Class instances that do not escape were removed by the optimizer.
- The fuzz target compiles the library sources and the fuzz file together in one module, so it does not exercise the
  code across a module boundary. The package tests do.
- Generations in `Pool` are 32 bit and wrap. A stale handle can name another value only after 4294967296 frees of
  that single slot (README, "What it does not provide"). `PoolTests` checks the wrap rule by setting a generation
  near the limit through a test hook. Nobody has run 2^32 real frees.

## Fuzzing

`scripts/fuzz-linux.sh [seconds]` builds `Fuzz/Fuzz.swift` with libFuzzer and AddressSanitizer inside a Linux Swift
container and runs it. The input bytes are read as a program of operations on an `Arena` or a `Pool`. Each result is
compared with a plain reference model (the same models as `ModelTests`, with invalid sizes, alignments and handles
mixed in). Any difference stops the process with a crash artifact.

Measured (2026-12-11, aarch64 Linux container, `-max_len=512`, fixed code at the commit that adds this page):

| Toolchain | Time | Executions | Result |
| :-- | :-- | :-- | :-- |
| Swift 6.2.4 | 301 s | 5457050 | no crash, no model mismatch |
| Swift 6.1.3 | 16 s | 387388 | no crash, no model mismatch |
| Swift 6.0.3 | 16 s | 319725 | no crash, no model mismatch |

The fuzzer can fail: with the generation increment removed from `Pool.free`, and separately with the alignment mask
removed from `Arena.alloc`, a 30 second run ended with a crash artifact and exit status 1 each time (scratch copies,
not committed). The CI workflow runs a 60 second session on every push. This is not proof of absence of defects: it
is evidence that no input found in these runs separates the library from the models.

## Compatibility policy once 1.0.0 is tagged

Versions follow semantic versioning.

- A **major** version is needed for: removing or renaming a public type or method, changing a signature, changing
  which error a call returns for a given input, changing the result of a call that the SPEC defines, or raising the
  minimum Swift version past a toolchain that is still listed as supported.
- A **minor** version may add API, and may add toolchain support.
- A **patch** version fixes defects without changing documented behavior.
- Deprecated API stays for at least one minor version and is announced in the CHANGELOG first.
- Behavior the README lists under "What it does not provide" (for example thread safety and the contents of
  uninitialized memory) is not part of the compatibility promise.
