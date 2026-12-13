# Stability

Labels: Measured (run here, output seen), Assessment (a judgment). Status values: Met, Partly met, Not met (no evidence yet). Date: 2026-12-11.

**Current status: experimental. Versions 0.x are not stable, and the owner keeps the library at 0.x on purpose for now.** "Stable" in this project means the 1.0.0 tag. Before
1.0.0 the public API may change in any minor version (see [CHANGELOG.md](../CHANGELOG.md)). This page lists what
1.0.0 requires and where each requirement stands. A requirement is only marked met when there is evidence in this
repository that anyone can re-run.

## Criteria for 1.0.0

| # | Requirement | Status | Evidence |
| :-- | :-- | :-- | :-- |
| 1 | Every case in `vectors/` passes | Met (Measured) | `ConformanceTests` runs all 33 cases (16 arena, 17 pool, 145 operations) on every CI run; since 0.3.0 the loader rejects unknown keys and missing fields, so a mistyped vector fails instead of passing vacuously |
| 2 | Behavior matches a simple reference model on random input | Met (Measured) | `ModelTests` (fixed seed) and the coverage guided fuzz target `Fuzz/Fuzz.swift` (section "Fuzzing"). Mutation testing (RESULTS.md, section 11): 37 of 42 hand-written mutants killed by the test suite before the audit additions; of the 5 survivors 3 cannot change behavior and 2 are now killed by new tests |
| 3 | No memory errors or leaks in library code | Met for the paths that are exercised (Measured) | the whole test suite under AddressSanitizer with leak detection fatal (`scripts/asan-linux.sh`; only the toolchain's XCTest runner is suppressed, and a mutant that never releases the arena block fails the run) and the fuzz target, which drives offsets, byte spans and typed spans and checks that allocations never overlap. Misuse of unsafe mode (an offset after `reset`, an offset outside the block) is the caller's error and is not tested |
| 4 | No reference counting or allocation in the hot path | Met for the harness loop (Measured) | [RESULTS.md](RESULTS.md); `scripts/check-zero-arc.sh` fails if the counts differ between 1 and 100000 iterations |
| 5 | Builds and passes on the supported toolchains | Partly met | the minimum is Swift 6.4 since 0.5.0 (0.4.0 needed 6.2). Linux: Swift 6.4.3, x86_64 and aarch64 in CI. macOS: Swift 6.4.3, installed from swift.org in CI and locally. Older toolchains refuse the package (`swift-tools-version: 6.4`) |
| 6 | The open points in the SPEC are decided | Met | the open points were decided on 2026-12-11 and applied as SPEC.md revision 1 (revision history at the end of SPEC.md); the 17 proposed vectors are merged |
| 7 | A second, independent implementation agrees with the vectors | Not met | only one implementation exists, so the vectors have not been checked by an independent reader |
| 8 | Used in a real project for a period of time without API changes | Not met | the owner plans to use it in a production project (2026-12-11); the API changed in 0.3.0 on purpose, before that use starts |
| 9 | Review by someone who did not write the code | Partly met | independent AI reviewers (separate model sessions given the code and the specification but not my conclusions, read-only), two rounds. Round 1: memory safety of the sources; found typed spans over uninitialized memory for types with invalid bit patterns (fixed with `FullyInhabited`). Round 2 (audit of 2026-12-11, four reviewers): specification conformance, public API and semver risk, documentation claims, test and CI gaps; findings and what was done with each are in RESULTS.md, section 11. That is not a human review and not a security audit. No human has reviewed it |
| 10 | Supported platform list is final | Not met | tested: macOS 15 or newer (arm64), Linux x86_64 and aarch64. Not built: iOS, tvOS, watchOS, visionOS, Android, WASI. 32-bit and bare metal targets are compiled in Embedded mode (armv6m, armv7em, riscv32, and 64-bit aarch64, riscv64) and run on wasm32 by `scripts/check-embedded.sh` (macOS CI job, since 0.5.5); the 32-bit handle index check is still untested. Windows is not supported (the library stops with a clear compile error). The final list is the owner's decision |
| 11 | Safe mode keeps its promise: no span use after `reset`, no span returned from a function, no use of an arena or pool after it was moved to a task, no element type with invalid bit patterns | Partly met (Measured) | `scripts/check-safety-compile.sh`, 50 snippets (4 run and must trap, 2 of them built with `-Ounchecked`; 2 run and must print a refusal; 1 is built in Swift 5 mode and must be refused; 4 record a hole, 1 records a limit), on Swift 6.4.3, built in release mode; since 0.3.0 an expected error only counts when it is reported on the line marked `rejected` in the snippet. The library builds without warnings under strict memory safety (`unsafe` markers counted by the command in RESULTS.md, section 11; `Arena` and `Pool` marked `@safe`, the unsafe functions marked `@unsafe`). Known gaps: a user type that conforms to `FullyInhabited` wrongly breaks the guarantee, and the compiler does not check or flag the conformance; a client that adds `@unchecked Sendable` to `Arena` overrides the unavailable conformance with only a warning; an arena in a class property cannot use safe mode at all; an arena stored in an actor or a global is checked at run time, not by the compiler: a `reset()` or the end of the arena while a span is alive traps (since the fix for the hole found 2026-12-11; `trap-*` checks); **an actor or global that passes its stored arena or pool to an `async` function and replaces it during that function's `await` makes the function use freed memory: an open compiler issue (swiftlang/swift#95425), documented as a rule, not closable in the library (`known-hole-borrowed-*`)**; a closure cannot capture an `ArenaSpan` declared with `let` when the arena is a `var` (a limit, `fail-arena-span-in-closure-of-var-arena`); an `InlineArray` of 4 GiB or more, whose size the current compiler computes modulo 2^32, is refused by the library's own conformance since 0.5.0 (`ok-huge-inline-array-refused`), but a user struct that contains one is not checked; **an `InlineArray` with a count of 2^32 or more is the same type at run time as the one with the count modulo 2^32, so `allocate` refuses it only where it is specialized (release); in a debug build it hands out a region of the wrong size (Measured; `known-hole-inline-array-count-of-2-to-the-32`)**; initialized allocation of `ArenaElement` types keeps the size check (`ok-huge-inline-array-refused-initialized`); **the guarantees need Swift 6 language mode and no `@preconcurrency import Terasering`: either one lets two threads share an arena, and allocations then overlap (Measured; `known-hole-preconcurrency-import`)**; since 0.5.1 Swift 5 mode does not compile (`fail-swift-5-language-mode`) and the `terasering-check` command plugin finds the import (`scripts/check-plugin.sh`). Not done: a review by a person |
| 12 | The public API does not depend on an experimental compiler feature | Not met | Measured: the package needs `-enable-experimental-feature Lifetimes` to compile on Swift 6.2.4 and 6.4.3 (still experimental in 6.4.3, Measured on macOS 2026-12-12). Callers do not need it. The spelling (`@_lifetime`, `_overrideLifetime`) may change, which would be a source change in the library. Since 0.5.5 the library target also enables the experimental `Extern` feature, used only in a bare metal Embedded build to declare `posix_memalign` and `free` |

Criteria 7 to 10 and 12 cannot be met by more testing. They need decisions or time from people.

## What the evidence does not cover

- The zero reference counting result (criterion 4) is for the harness loop in `Harness/`, on the compiler versions
  listed in RESULTS.md. It says nothing about other code that calls the library, and a build in which the hot methods
  are not inlined into the caller was measured at about 9 times slower (RESULTS.md, builds A and B).
- 32-bit platforms are built in CI only in Embedded mode (wasm32 runs, since 0.5.5). Before 0.5.3 an arena left its live-span count uninitialized where `Int` is 4 bytes (found by an Embedded Swift build for wasm32). `Pool` compares handle indices as 64-bit values since 0.3.0, so an index above 2^31 reports `invalidHandle` instead of trapping where `Int` is 32 bits; that was found by reading the code and is not tested.
- `ChainedArena` (since 0.5.5) is outside the specification; its size policy and reset default may still change in a minor release.
- `Arena` and `Pool` have no locking. `ArenaBank` (since 0.5.4, v0: its API may still change in a minor release) has a `Mutex` around its list of spare arenas only, and hands each task its own arena. `Arena` and `Pool` are not `Sendable`, and the compile checks show that using one again after moving it into a task is rejected. No test runs two threads on one instance, and no sanitizer for data races (ThreadSanitizer) was run. Sharing an instance by some route the compiler does not see (for example through an unsafe pointer the caller made) is not protected.
- Swift 6.2.4 on Linux crashed on one span pattern (reading a `MutableRawSpan` that came from a borrowed noncopyable value). The API avoids that type now (RESULTS.md, section 8), but other span patterns that nobody has tried could hit similar compiler bugs. The span features are experimental in the compiler, and criterion 12 tracks that.
- Safe mode costs about 20 % over unsafe mode in an arena-only loop and was within noise in a mixed loop, and the in-block cursor made unsafe mode about 15 % slower than before (RESULTS.md, section 10, AC power). The "no overhead" wording applies to allocation, reference counting and locking, not to the index checks.
- The baseline numbers (RESULTS.md, sections 9 and 10) are from one pair of synthetic loops on one virtual machine, measured on battery power and again on AC power. They show the order of magnitude against `malloc`, `Array` and escaping class instances, not a general speed claim. Class instances that do not escape were removed by the optimizer.
- The fuzz target compiles the library sources and the fuzz file together in one module, so it does not exercise the
  code across a module boundary. The package tests do.
- Generations in `Pool` are 32 bit and wrap. A stale handle can name another value only after 4294967296 frees of
  that single slot (docs/SAFETY.md, "What it does not provide"). `PoolTests` checks the wrap rule by setting a generation
  near the limit through a test hook. Nobody has run 2^32 real frees.

## Fuzzing

`scripts/fuzz-linux.sh [seconds]` builds `Fuzz/Fuzz.swift` with libFuzzer and AddressSanitizer inside a Linux Swift
container and runs it. The input bytes are read as a program of operations on an `Arena` or a `Pool`. Each result is
compared with a plain reference model (the same models as `ModelTests`, with invalid sizes, alignments and handles
mixed in). Any difference stops the process with a crash artifact.

Measured (2026-12-11, aarch64 Linux container, `-max_len=512`). The first three rows are historical: they ran before safe mode existed, and Swift 6.0 and 6.1 are no longer supported.

| Toolchain | Time | Executions | Result |
| :-- | :-- | :-- | :-- |
| Swift 6.2.4 | 301 s | 5457050 | no crash, no model mismatch |
| Swift 6.1.3 | 16 s | 387388 | no crash, no model mismatch |
| Swift 6.0.3 | 16 s | 319725 | no crash, no model mismatch |
| Swift 6.2.4, at 0.2.0 | 901 s | 21064410 | no crash, no model mismatch |
| Swift 6.2.4, 0.3.0 target (span positions, no overlap, three pool element types) | 901 s | 12867752 | no crash, no model mismatch |
| Swift 6.2.4, 0.4.0 target (also the live-span count inside and after every span), 2026-12-12, seed 1058111356 | 901 s | 10853687 | no crash, no model mismatch |

The fuzzer can fail: with the generation increment removed from `Pool.free`, and separately with the alignment mask
removed from `Arena.alloc`, a 30 second run ended with a crash artifact and exit status 1 each time (scratch copies,
not committed). Since 0.3.0 the fuzz target also checks that every span starts where the offset rules say and that no two allocations overlap: a mutant that shifts byte spans one byte down was caught in a 60 second run. The CI workflow runs a 60 second session on pushes to `main` and on pull requests, with a random seed that the log prints. This is not proof of absence of defects: it
is evidence that no input found in these runs separates the library from the models.

## Compatibility policy once 1.0.0 is tagged

Versions follow semantic versioning.

- A **major** version is needed for: removing or renaming a public type or method, changing a signature, changing
  which error a call returns for a given input, changing the result of a call that the SPEC defines, or raising the
  minimum Swift version past a toolchain that is still listed as supported.
- A **minor** version may add API, and may add toolchain support.
- A **patch** version fixes defects without changing documented behavior.
- Deprecated API stays for at least one minor version and is announced in the CHANGELOG first. (This rule is already followed before 1.0.0: the 0.2.0 names stay deprecated in 0.3.0.)
- The error enums are closed: they are the error names of the specification. Adding a case is a major version.
- Binary distribution with library evolution is not supported: the hot methods are `@inlinable`, so their bodies and the internal names they use are compiled into clients. Source use through SwiftPM is the supported way.
- Behavior docs/SAFETY.md lists under "What it does not provide" (for example thread safety and the contents of
  uninitialized memory) is not part of the compatibility promise.
