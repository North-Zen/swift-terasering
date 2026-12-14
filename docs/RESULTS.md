# Results: zero reference counting in the hot path

Labels: Measured (run here, output seen), Hypothesis, Assessment. Date: 2026-12-11.
This covers SPEC.md section 7, item 3 (guarantees 5.1 and 5.2) for this Swift implementation.

Two builds were measured. **Build A** (commit `ce2de1f`): public methods not inlinable, so `Pool` and `Arena` are
called through the module boundary. **Build B** (the commit that follows it): the hot methods are `@inlinable` and the
stored properties `@usableFromInline`, so the compiler can specialize and inline them into the caller. The ARC
result is the same for both. Sections below say which build each number belongs to.

Sections 1 to 7 were measured on the build before safe mode was added (commit `4f11fc9` and earlier, cursor kept in the
arena struct, unsafe offsets only). **Section 8 covers the build that adds safe mode.**

## Setup

| Item | Value |
| :-- | :-- |
| Linux toolchain | `docker.io/library/swift:6.2`, Swift 6.2.4 (swift-6.2.4-RELEASE), target aarch64-unknown-linux-gnu |
| Linux kernel (Podman VM) | Linux 6.17.7-300.fc43.aarch64 |
| perf image | `localhost/arcgc-prof` (Swift 6.2.4, perf 6.8.0-155 from `/usr/lib/linux-tools-6.8.0-155/perf`), run with `--privileged` |
| macOS | 26.5, Apple Swift 6.2.3 (swiftlang-6.2.3.3.21), arm64-apple-macosx26.0 |
| Build | `swift build -c release` in `Harness/` (a separate package that depends on the library by path) |
| Harness | `Harness/Sources/HotLoop/main.swift`: `hot(iterations:arena:pool:)`, `@inline(never)`. Per iteration: `arena.reset`, 2 `arena.alloc`, 2 stores and loads, 2 `pool.allocate`, 1 `pool.set`, 2 `pool.get`, 2 `pool.free` |
| Counting shim | `tools/arc-shim/shim.c`, LD_PRELOAD, counts `swift_retain`, `swift_release`, `swift_bridgeObjectRetain/Release`, `swift_allocObject`, `swift_slowAlloc` |

Commands (from the repository root):

```
podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.2 sh /src/scripts/zero-arc-linux.sh
podman run --rm --privileged -v "$PWD":/src:ro localhost/arcgc-prof sh /src/scripts/perf-linux.sh
(cd Harness && swift build -c release && otool -tV .build/release/HotLoop)     # macOS disassembly
podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.2 sh /src/scripts/time-linux.sh   # wall time
```

## 1. Call counts (Measured, builds A and B)

Checksums are correct by hand calculation (5i + 2 per iteration, 24999950000 for 100000 iterations), so the loop did
the intended work and no error path ran (an error would add 1000000007 to the checksum).

| Iterations | retain | release | bridgeRetain | bridgeRelease | allocObject | slowAlloc |
| --: | --: | --: | --: | --: | --: | --: |
| 1 | 0 | 3 | 1 | 6 | 1 | 0 |
| 100000 | 0 | 3 | 1 | 6 | 1 | 0 |

Identical for build A and build B. The counts do not change between 1 and 100000 iterations, so the cost per
iteration is zero for every counted call. The nonzero constants are start-up work by the runtime and the harness
(argument handling, `print`).

**Verdict (Measured): PASS.** Zero retain, release and allocObject per iteration inside the loop, on Linux aarch64, Swift 6.2.4.

Limits of this check: the shim sees only calls that go through the dynamic symbol table (code in the executable calling
the runtime library). Calls made inside the runtime library are not seen. That is why checks 2 and 3 exist.

## 2. Disassembly of the hot function (Measured)

Hot function `$s7HotLoop3hot10iterations5arena4pools6UInt64VSi_10Terasering5ArenaVzAH4PoolVySiGztF`.

**Build A, Linux aarch64:** 140 instruction lines, 10 `bl`: the calls to `Arena.alloc` (2), `Pool.allocate` (2),
`get` (2), `set` (1), `free` (2), and one `__swift_instantiateConcreteTypeFromMangledName`. macOS arm64: 144
instructions, the same 10 calls.

**Build B, Linux aarch64:** 170 instruction lines, 12 `bl`, none to `Arena` or `Pool` functions (they are inlined).
The calls left are 6 `PoolError` and 2 `ArenaError` witness-table accessors and 4 `swift_willThrowTypedImpl`, which belong
to the throwing branches. **macOS arm64:** 224 instructions, 12 calls: 6 `PoolError` and 2 `ArenaError` witness-table
accessors, 2 `swift_willThrowTypedImpl`, 2 `_stdlib_isOSVersionAtLeast` (availability checks next to the throw hook).
I did not trace control flow to prove these sit only on error branches. The checksum shows that no error ran.

In every build and on both platforms: no mention of `swift_retain`, `swift_release`, `swift_allocObject`,
`swift_bridgeObject*`, `swift_slowAlloc` or `swift_beginAccess` in the hot function.

Static scan of all Terasering functions in the Linux binary (builds A and B): the only branch targets that are
allocation or reference counting are `posix_memalign` (in the two `init` functions, creation only), and
`swift_retain`, `swift_release`, `swift_release_n` inside `ScopeGuard` (it holds a closure; it is not used in the hot
path). `Arena.alloc`, `Pool.allocate`, `free`, `get`, `set`, `reset` contain none.

This is presence of call sites plus the dynamic counts above. It is not a proof for other targets or compilers.

## 3. Wall time (Measured, indicative)

`scripts/time-linux.sh`: 300000000 iterations of the loop, Linux aarch64 in the Podman VM, Swift 6.2.4, release build.
Shared VM, no CPU pinning. Build A was built from commit `ce2de1f` in a separate worktree.

**Power state matters.** The first session was run with the Mac on battery or an unrecorded power state (not noted at
the time). The second was run on AC power with Low Power Mode off (`pmset -g batt`: AC Power, `lowpowermode 0`).

| Build | Power | Run 1 | Run 2 | Run 3 | Mean | Per iteration |
| :-- | :-- | --: | --: | --: | --: | --: |
| A (not inlinable) | unrecorded | 13.321 s | 13.318 s | 13.323 s | 13.321 s | about 44 ns |
| B (`@inlinable`) | unrecorded | 1.515 s | 1.519 s | 1.515 s | 1.516 s | about 5.1 ns |
| A (not inlinable) | AC, Low Power off | 8.901 s | 8.400 s | 8.282 s | 8.528 s | about 28 ns |
| B (`@inlinable`) | AC, Low Power off | 0.927 s | 0.938 s | 0.946 s | 0.937 s | about 3.1 ns |

Ratio A to B: about 8.8 in the first session, about 9.1 on AC power. The absolute times differ by about 1.6 times
between the sessions, so absolute times from one session must not be compared with the other. Build A also varied more
on AC power (8.28 to 8.90 s) than before. This is one synthetic loop on one machine; it is not a general speed claim
for the library. Measured: on this loop build B was about 9 times faster than build A in both sessions.

## 4. perf (Measured, indicative)

`perf record -e cpu-clock -F 499`, 300000000 iterations, self time by symbol.

**Build A** (6672 samples): `Pool.slot(of:)` 16.4 %, `hot` 15.4 %, `Pool.allocate` 14.2 %, `Arena.alloc` 11.2 %,
`Pool.free` 11.1 %, `memcpy@plt` 8.2 %, `Pool.set` 4.5 %, `Pool.get` 2.7 %, runtime value witness
`initializeWithTake` 2.5 %, `__swift_instantiateConcreteTypeFromMangledName` 1.0 %, and about 12 % in unnamed addresses
that I did not resolve. Build A was calling generic entry points of `Pool<Int>` and copying elements through type
metadata (`memcpy@plt`, value witnesses). No retain, release, allocObject or malloc symbol among the top entries.

**Build B** (758 samples): 100.00 % in `hot`. No sample in any allocator, reference counting or runtime symbol.

## 5. Other toolchains and test runs (Measured)

- Build B on `docker.io/library/swift:6.4.3` (Swift 6.4.3, same aarch64 Linux VM): counts identical for 1 and 100000
  iterations (retain 0, release 3, bridgeRetain 1, bridgeRelease 6, allocObject 1, slowAlloc 0). Hot function 169
  instruction lines, no branch to a named symbol, no mention of retain, release or alloc. Its `bl` targets are the same
  kinds as on 6.2.4: error-path witness-table accessors and `swift_willThrowTypedImpl`.
- All 45 tests pass on Linux (swift:6.2, Swift 6.2.4) in debug and in release (`-c release -Xswiftc -enable-testing`),
  and on macOS in debug and in release.

## 6. Sanitizer and randomized tests (Measured)

- `scripts/asan-linux.sh` (Swift 6.2.4, aarch64 Linux): the full suite, 48 tests, passes under AddressSanitizer with
  `allocator_may_return_null=1`. That option is needed because the tests request absurd sizes on purpose (to check
  `outOfMemory`) and the sanitizer otherwise aborts on such a request. With leak detection on, the process exits 1
  because LeakSanitizer reports 368 bytes in 6 allocations; every one of them is in the toolchain's XCTest runner
  and none has a Terasering frame (the script greps for it). With leak detection off the run is clean (exit 0).
- UndefinedBehaviorSanitizer is not supported by this toolchain for this target (`unsupported option
  '-sanitize=undefined'`). Not run. ThreadSanitizer was not run (no thread-safety claim is made).
- `ModelTests`: 300 rounds each of random operations on the arena and the pool, compared with simple reference
  models (fixed seed). Mutation check (Measured): changing the pool so that it ignores the generation, or so that it
  breaks the LIFO order, makes these tests fail, along with the unit tests that cover those rules.

## 7. x86_64 Linux and CI (Measured)

GitHub Actions run 48745621749 (https://github.com/archmage-io/swift-terasering/actions/runs/48745621749), runner
`ubuntu-latest`, kernel `Linux 7.0.0-1020-azure x86_64`, containers `swift:6.2` (Swift 6.2.4) and `swift:6.4.3`
(Swift 6.4.3), target x86_64-unknown-linux-gnu, date 2026-12-11:

- 48 tests pass in debug, in release (`-enable-testing`) and under AddressSanitizer, on both toolchains.
- `scripts/check-zero-arc.sh` PASS on both: counts identical for 1 and 100000 iterations (retain 0, release 3,
  bridgeRetain 1, bridgeRelease 6, allocObject 1, slowAlloc 0), correct checksums, and no retain, release or allocation
  entry point in the hot function (167 disassembly lines on 6.2.4, 166 on 6.4.3).
- The macOS job (`macos-26`) also passed (tests in debug and in release).
- Negative check (Measured): when the harness loop was changed to create a class instance each iteration,
  `check-zero-arc.sh` reported FAIL (release 100003 vs 4, allocObject 100002 vs 3, and the hot function called
  `swift_allocObject` and `swift_release`). So the check can fail.

## 8. Safe mode (Measured, build with spans)

Build: the commit that adds `Arena.allocate(_:count:)`, `allocateBytes(size:align:)` and the in-block cursor. The harness
now has two hot functions with the same checksum: `hot` (offsets and raw pointers, unsafe mode) and `hotSafe` (typed
spans with checked indices). Linux aarch64 in the Podman VM, Swift 6.2.4 and 6.4.3, release build.

**Call counts and disassembly (`scripts/check-zero-arc.sh`, both modes, both toolchains): PASS.**

| Mode | Iterations | retain | release | bridgeRetain | bridgeRelease | allocObject | slowAlloc |
| :-- | --: | --: | --: | --: | --: | --: | --: |
| unsafe | 1 and 100000 | 0 | 5 | 2 | 8 | 1 | 0 |
| safe | 1 and 100000 | 0 | 5 | 2 | 8 | 1 | 0 |

The counts are equal at 1 and at 100000 iterations in each mode, and the checksums are the expected ones. The start-up
constants are higher than in section 1 (release 5 instead of 3, bridgeRetain 2 instead of 1) because the harness now
reads a second argument. The hot function has 158 disassembly lines in unsafe mode and 186 in safe mode on both
toolchains, with no mention of retain, release, allocation or `swift_beginAccess`.

Negative check: a class instance stored in a global from inside the safe loop made the check FAIL (retain 100000 vs 1,
allocObject 100001 vs 2 between 100000 and 1 iterations, and the hot function called `swift_allocObject` and
`swift_release`). A first attempt that created a local instance passed, because the compiler placed it on the stack
(allocObject stayed 1); that was not a real allocation and is not counted as evidence.

**Wall time (`HotLoop 300000000`, 5 runs each, alternating in one container session):**

| Build | Runs (s) | Mean | Per iteration |
| :-- | :-- | --: | --: |
| before this change (`4f11fc9`), unsafe | 1.5155, 1.5149, 1.5145, 1.5149, 1.5151 | 1.515 s | about 5.05 ns |
| this change, unsafe mode | 1.7405, 1.7416, 1.7438, 1.7413, 1.7399 | 1.741 s | about 5.80 ns |
| this change, safe mode | 1.7843, 1.7777, 1.7756, 1.7777, 1.7764 | 1.778 s | about 5.93 ns |

Ratios: unsafe mode is about 15 % slower than before the change (1.741 vs 1.515); safe mode is about 2 % slower than
unsafe mode (1.778 vs 1.741). Power state: on battery at 100 %, Low Power Mode on (`pmset -g`: `lowpowermode 1`). The
absolute times must not be compared with section 3 (AC power, Low Power off). The three builds ran in the same session,
so the ratios are comparable with each other. Re-measured on AC power in section 10.

Reading (Assessment, not verified by disassembly): the 15 % comes from keeping the cursor in memory, because the
compiler cannot keep it in a register while the loop stores into arena memory. The 2 % is the cost of the index checks
and the span bookkeeping. This is one synthetic loop on one machine, not a general speed claim.

**What the compiler accepts and refuses (`scripts/check-safety-compile.sh`, Swift 6.2.4 and 6.4.3 on Linux, Swift 6.2.3
on macOS): 11 of 11 pass at 0.2.0.** (The first seven are in the table. The last four are in the rows below it. Section 11 has the 22 checks of 0.3.0.) Each snippet is built as a separate consumer package without the experimental flag.

| Snippet | Expected | Compiler message matched |
| :-- | :-- | :-- |
| two spans alive, then `reset()` after they end | compiles | |
| `reset()` while a span is alive | refused | `overlapping accesses` |
| returning a span from a function in client code | refused | `cannot return a ~Escapable result` |
| arena used again after it was moved into a task | refused | `data race` |
| pool used again after it was moved into a task | refused | `data race` |
| arena moved into a task and not used again | compiles | |
| arena passed as `consuming sending` to an async function | compiles | |
| reading a span of bytes in a release build | compiles | |
| safe mode in code built with strict memory safety and warnings as errors | compiles | |
| `unsafePointer(at:)` called without `unsafe` in such code | refused | `not marked with 'unsafe'` |
| `unsafePointer(at:)` and `Pool.unsafeSet` called with `unsafe` | compiles | |

An "expect-error" check passes only when the build fails and the output contains the matched text. Two early snippets of
mine failed this way (one compiled because moving into a task is allowed, one was refused for another reason), which is
how the script was shown to discriminate.

**Tests and fuzzing:** 58 tests pass on macOS (Swift 6.2.3), on Linux Swift 6.2.4 and 6.4.3 in debug, and under
AddressSanitizer (leak detection off, as in section 6). The fuzz target now also drives the raw and typed span paths: 20
second runs gave 600076 executions (6.2.4) and 586294 (6.4.3) with no crash and no model mismatch. Mutation check
(30 second runs on scratch copies): a byte span one element too long, and a typed span one element too long, were both caught
(exit status 1). A bug in my first version of the fuzz target (an integer conversion that trapped) was found by the
fuzzer itself and fixed.

**A compiler crash that shaped the API (Measured, Swift 6.2.4 on Linux aarch64 and x86_64).** The first version of
`allocateBytes` returned a `MutableRawSpan`. Reading from it (`byteCount`, `unsafeLoad`) in an optimized build crashed the
compiler (`Found ownership error?!`, pass `CopyPropagation`), in client code and in tests built with `-c release
-Xswiftc -enable-testing`. It did not crash on macOS (Swift 6.2.3) or on Swift 6.4.3. A `MutableRawSpan` over a plain
buffer without Terasering did not crash, and making `allocateBytes` non-inlinable did not help. Typed `MutableSpan<T>`
reads did not crash in any test. `allocateBytes` now returns `MutableSpan<UInt8>`, and `scripts/check-safety-compile.sh`
builds every snippet in release mode, with one that reads a byte span. This was found by CI, not by my local runs, which
had not included that build mode.

**The experimental feature (Measured):** without `-enable-experimental-feature Lifetimes` a method that returns a span
does not compile (`a method cannot return a ~Escapable result`) on Swift 6.2.4 and on 6.4.3. Consumers do not need the
flag to call the library (the compile checks build without it).

## 9. Baseline comparison (Measured)

`scripts/bench-linux.sh` builds `Bench/` (a separate package) and runs the same work with Terasering and with the usual
alternatives. Linux aarch64 in the Podman VM, Swift 6.2.4, release build, 100000000 iterations, 3 runs per variant,
interleaved. Power state: battery at 100 %, Low Power Mode off (`pmset -g`: `lowpowermode 0`). Indicative only: shared
VM, no CPU pinning.

**Validity gate.** A baseline that does not allocate on every iteration is not a baseline. The script runs each variant
with a `malloc` counting shim (`tools/malloc-count/malloc-count.c`, LD_PRELOAD, counts the process and the libraries it
loads) at 1 and at 100000 iterations. Baselines must show at least one more `malloc` per iteration; Terasering and the
hand-written array must show no growth (a difference below 100 is start-up noise: the shim counted 101 and 105 calls
for the safe arena loop at 1 and 100000 iterations). Every variant also prints a checksum that must equal the formula.
The final run printed `BENCH VALID`.

Two earlier versions of this benchmark were wrong, and that is why the gate exists. First, class instances that did not
escape the loop were removed by the optimizer (0.002 s for 100000000 iterations; zero `malloc` growth). Second, the
`allocObject` and `slowAlloc` counts of the older arc shim did not see `Array` allocation, which happens inside the
runtime library. Escaping objects and the `malloc` shim fix both.

| Variant | What it does per iteration | malloc calls at 1 / 100000 iterations | Mean time | Per iteration |
| :-- | :-- | :-- | --: | --: |
| `scratch-terasering-unsafe` | 2 buffers from an `Arena` (offsets), write, read, reset | 104 / 104 | 0.0824 s | 0.82 ns |
| `scratch-terasering-safe` | the same with checked spans | 101 / 105 | 0.1105 s | 1.10 ns |
| `scratch-malloc` | 2 buffers from `UnsafeMutablePointer.allocate`, `deallocate` | 101 / 200103 | 2.1850 s | 21.85 ns |
| `scratch-array` | 2 small `[UInt64]` values | 102 / 200100 | 7.1207 s | 71.21 ns |
| `scratch-class-escaping` | 2 class instances stored in a global, so they outlive the iteration | 103 / 200105 | 13.3569 s | 133.57 ns |
| `scratch-class-nonescaping` | 2 class instances that do not leave the iteration | 103 / 103 | 0.0021 s | 0.02 ns (optimized away, not a baseline) |
| `handles-terasering-pool` | 2 values in a `Pool` (checked handles), set, get, free both | 104 / 108 | 0.2584 s | 2.58 ns |
| `handles-hand-written-array` | 2 values in arrays with a free stack, no generations, no handle checks | 105 / 105 | 0.3107 s | 3.11 ns |
| `handles-class-escaping` | 2 class instances stored in a global | 103 / 200105 | 13.3253 s | 133.25 ns |
| `handles-class-nonescaping` | 2 class instances that do not leave the iteration | 103 / 103 | 0.0021 s | 0.02 ns (optimized away, not a baseline) |

Individual runs (s). `scratch-terasering-unsafe` 0.0824, 0.0823, 0.0826; `scratch-terasering-safe` 0.1104, 0.1104,
0.1106; `scratch-malloc` 2.1848, 2.1842, 2.1862; `scratch-array` 7.1715, 7.0991, 7.0917; `scratch-class-escaping` 13.5255,
13.5334, 13.0118; `handles-terasering-pool` 0.2521, 0.2689, 0.2540; `handles-hand-written-array` 0.3059, 0.3162, 0.3100;
`handles-class-escaping` 12.9139, 14.1549, 12.9072.

Reading (Assessment):
- In loops where the optimizer cannot remove the allocation, the arena is about 20 to 160 times cheaper per iteration than
  the alternatives measured here. The comparison depends on what the loop does, and the `Array` and class variants
  include the reference counting that comes with them, and for the class variants a store into a global that
  retains and releases.
- Safe mode cost about 34 % more than unsafe mode in this arena-only loop (1.10 ns against 0.82 ns). In section 8, in a
  loop that also uses the pool, it was about 2 %. The cost is the index checks and span bookkeeping and is a larger
  share when the loop does nothing else.
- `Pool` was not slower than a hand-written array with an unchecked free stack in this loop (2.58 ns against
  3.11 ns), although it checks handles and generations. I did not look into why; it may be that the standard library
  `Array` operations (`removeLast`, `append`, bounds and uniqueness checks) cost more than the pool's single pass.
  This is not a claim that `Pool` is faster than every hand-written structure.
- When allocations do not escape the loop, the optimizer removed them completely (0.02 ns). In that case this library is
  not needed.

## 10. Re-measurement on AC power (0.2.0 tree)

Mac on AC power, Low Power Mode off (`pmset -g batt`: charging at 100 %, `lowpowermode 0`, before and after). Linux
aarch64 in the Podman VM, release builds, `swift:6.2` (6.2.4) for the first two parts and `swift:6.4.3` for the third.
This tree includes `AnyBitPattern`, so it is also a check that the type restriction did not change the generated loops.

**Old build against new (the section 8 loop, 5 runs interleaved, mean).** Build `4f11fc9` (before safe mode) 0.9429 s;
new, unsafe mode 1.0855 s (15 % more); new, safe mode 1.0651 s (13 % more). In this mixed loop the safe build was not
slower than the unsafe build (the difference of 2 % is within the run-to-run spread). The cost against the old build
comes from keeping the cursor in memory (Measured; the cause is an Assessment).

**Baseline benchmark (100M iterations, 3 runs, mean; `BENCH VALID`, malloc counts as in section 9).**

| Variant | Per iteration |
| :-- | --: |
| `scratch-terasering-unsafe` | 0.82 ns |
| `scratch-terasering-safe` | 0.98 ns |
| `scratch-malloc` | 21.80 ns |
| `scratch-array` | 70.98 ns |
| `scratch-class-escaping` | 127.58 ns |
| `handles-terasering-pool` | 2.48 ns |
| `handles-hand-written-array` | 3.00 ns |
| `handles-class-escaping` | 127.62 ns |
| class variants that do not escape | 0.02 ns (optimized away) |

Safe mode cost about 20 % more than unsafe mode in the arena-only loop (0.98 ns against 0.82 ns), less than the 34 %
of section 9, which was measured on battery.

**Comparison with core-swift:** see `docs/COMPARISON.md` (second session).

## 11. Audit of 2026-12-11 (0.3.0)

Four independent AI reviewers (separate model sessions, read-only, given the code but not my conclusions) looked at
specification conformance, public API and semver risk, documentation claims, and test and CI gaps. Mutation testing, a
long fuzz run and an API comparison were run here. What was found, and what was done:

**Mutation testing (Measured, macOS, Swift 6.2.3, `swift test` in debug, on a copy of the 0.2.0 tree).** 42 hand-written
mutants of `Arena.swift` and `Pool.swift`, one change each (comparison flipped, a check removed, an error swapped, an
increment dropped, a region moved). 37 were killed by the test suite. The 5 survivors:

| Mutant | Why it survived | Now |
| :-- | :-- | :-- |
| padded cursor overflow reports `invalidArgument` | the overflow cannot happen: the cursor is at most `capacity`, which is at most `Int.max - 16` | equivalent, kept as a defensive check |
| `allocate` accepts `count == 0` | `bump` rejects size 0 with the same error | equivalent; a test now pins `count: Int.min` to `invalidArgument` |
| `capacity + 16` overflow not checked | the wrapped size makes the system allocation fail, which reports the same `outOfMemory` | equivalent, kept |
| `Pool` rejects capacity 4294967295 | creating that pool needs about 20 GB, so no test did | killed: the range rule is a function, tested at both bounds |
| `Pool` block aligned to 16 only | no Swift type has an alignment above 16 on the tested platforms (Measured: SIMD types report 16 on arm64) | equivalent there; element alignment is now asserted |

Reviewers listed further mutants that would survive (stride replaced by size, alignment replaced by stride, the pool
regions misaligned for odd capacities, the debug assertions removed). Tests now cover each: a type with size 9, stride 16
and alignment 8; the pool layout for four element types and eight capacities; exit tests that expect the debug
assertions to stop the process. Measured: weakening the `Pool` assertion to accept `capacity` made two exit tests fail.

**Fuzzing (Measured, Swift 6.2.4, aarch64 container).** At 0.2.0: 901 s, 21064410 runs, no crash. The 0.3.0 target also
checks span positions and that no two allocations overlap (every allocated byte is tagged and read back), runs the pool
with `Int`, `UInt8` and a 9 byte struct, and checks the value `free` returns. Two mutants were run against it for 60 s:
one that leaves the cursor one byte short (caught by the `used` check) and one that shifts byte spans one byte down while
`used` stays right (caught by the new span position check: "byte span does not start at 256").
The 0.3.0 target ran for 901 s: 12867752 runs (fewer per second than before, because every operation now reads back
every tagged byte), seed 571344076, no crash, no model mismatch.

**AddressSanitizer leak gate (Measured, Swift 6.2.4).** The old gate searched leak stacks for Terasering symbols, which
passes silently when symbols are missing. Now leak detection is fatal with one suppression (`libXCTest.so`, 6
allocations, 368 bytes at exit). A mutant whose `deinit` does not release the arena block made the run fail (exit 1).

**Compile checks.** 22 snippets; all pass on macOS with Swift 6.2.3 and on Linux with Swift 6.2.4 and 6.4.3 (see the
verification run of the 0.3.0 commit). Swift 6.4 colors its diagnostics, which the stricter matching did not expect at
first: all failing checks reported FAIL on 6.4.3 until the script removed the color codes.

**Verification of the 0.3.0 tree (Measured, 2026-12-11).** Swift 6.2.4 (aarch64 container): `scripts/verify.sh --linux`
passes (75 tests, ASan with fatal leak detection, zero reference counting, 22 compile checks, 60 s fuzz). Swift 6.4.3
(aarch64 container): 75 tests in debug, 71 in release (the 4 exit tests for debug assertions exist only in debug
builds), ASan passes, zero reference counting passes (safe mode hot function: 190 disassembly lines, 186 at 0.2.0),
22 compile checks pass. macOS, Swift 6.2.3: 75 tests and 22 compile checks pass. The stricter matching (the error must be on the line marked `rejected`) showed
that two "data race" checks and the "cannot return" check report their error on a different line than the snippet's
comment said; the diagnostics were the right ones, and the markers were moved. Two claims in the 0.2.0 documentation were
wrong and are corrected: an arena in a global (static) variable does hand out spans, and `reset` while one is alive is
still refused; and the unavailable `Sendable` conformance added in 0.3.0 can be overridden by a client with
`@unchecked @retroactive Sendable`, which the compiler only warns about (Measured, Swift 6.2.3).

**Public API comparison (Measured).** `swift package diagnose-api-breaking-changes 0.1.1` (a tag removed later) on the 0.2.0 tree reported one
breaking change: `Arena.pointer(at:)` renamed to `unsafePointer(at:)`. CI now runs the same comparison against the last
tag and reports it (it does not fail the build before 1.0.0).

**Counting `unsafe` markers.** `grep -v '^\s*//' Sources/Terasering/*.swift | grep -oE '(^|[^@a-zA-Z_])unsafe [^ ]' | wc -l`
gives 56 at 0.3.0 (the deprecated forwarding methods add some); `grep -oE '@unsafe'` on the same input gives 5.

**Specification review (Assessment by the reviewer, checked here).** All 33 cases were worked through by hand against
the code with no mismatch. Wording problems in SPEC 7.1 were fixed (a case has `ops` or `create_error`; only pool values
are limited to 32 bits). One real defect for 32-bit targets: `Int(handle.index)` traps where `Int` is 32 bits and the
index is 2^31 or more; fixed by comparing as `UInt64`. Not tested, because no 32-bit target is built.

**API review.** The owner decided the changes listed in CHANGELOG.md under 0.3.0 (typed handles, `free` returning the
value, stdlib style names with deprecated forwarding methods, `FullyInhabited`, `Arena` not `Sendable`, `ScopeGuard`
leaving the library) and kept the error enums as the specification names them.

## 12. Real use in an actor based gateway, and the fix (0.4.0)

**How it was found.** On 2026-12-11 the library (0.3.0, from GitHub) was tried in an existing edge gateway: Swift
6.2, SwiftNIO, ServiceLifecycle, actors for the MQTT link and the statistics, a bridge loop that reads Modbus registers
and publishes JSON. The experiment (EXP-005, kept on a branch of that private repository) asked two questions: does
the gateway gain anything, and does the API fit code made of actors and `await`.

**Gain for the gateway (Measured, Linux aarch64 container, Swift 6.2.4, 5 runs of 1000000 cycles, release).** The cost
of one cycle's payload was the formatter, not memory allocation:

| Payload encoding | malloc per cycle | Time per cycle |
| :-- | --: | --: |
| as in the gateway (`ISO8601DateFormatter()` per cycle, `String`, `Array(utf8)`) | 401 | 53.1 µs |
| the same with one formatter made once | 20 | 2.36 µs |
| hand-written encoder into an arena span, copied into `[UInt8]` | 3 | 0.42 µs |
| the same encoder into one reused `[UInt8]`, no Terasering | 2 | 0.26 µs |

The arena was slower than a reused array because the gateway's publish call takes `[UInt8]`, which forces a copy out
of the arena (Assessment). Conclusion for that gateway: do not add the library; make the formatter once.

**API fit (Measured, Swift 6.2.4 and 6.4.3, same results).** One probe per pattern:

| Pattern | Compiler | Run |
| :-- | :-- | :-- |
| arena as a stored property of a `Service` struct | refused (a `Copyable` struct cannot hold it) | |
| arena local to `run()`, a span alive across an `await` | accepted | correct |
| arena as an actor property, `Arena?` taken out into a local and put back | accepted | correct |
| actor-held arena, `reset()` in the same method while a span is alive | accepted | trap ("Simultaneous accesses") |
| actor-held arena, a span kept across an `await`, a second call resets and allocates | **accepted** | **no trap; the span read the other allocation's byte** |
| the same with a `@MainActor` static | **accepted** | **no trap; same wrong read** |

**Root cause of the hole.** A span's borrow of the arena is checked by the compiler when the arena is a local. For an
actor property or a global, Swift checks conflicting accesses at run time, and that record is kept per task: the
second call runs in another task during the first call's `await`, so its `reset()` does not see the first call's
borrow (Assessment, consistent with the measurements: the same conflict inside one task traps). Making `allocate`
`mutating` was tried on a copy and did not close it (Measured).

**The fix.** `allocate` and `allocateBytes` return `ArenaSpan`, a noncopyable, non-escapable view with a `deinit`. The
arena's block header counts the live spans (the 8 bytes after the cursor, inside the existing 16 byte header);
`reset()` and the arena's `deinit` trap while the count is not 0. The count lives in the block, so it stays right when
an arena is moved or swapped. Measured, Swift 6.2.3 (macOS), 6.2.4 and 6.4.3 (Linux):
- both wrong-read probes now stop with a trap before the span reads back (checks `trap-actor-reentrancy` and
  `trap-global-reentrancy`, which require exit status 132 or 133 and no wrong output; tests `reentrantResetStops`
  and `reentrantReplacementStops`, which require the trap signal and use a handshake instead of sleeps);
- removing the check in `reset()` makes `reentrantResetStops` fail; removing the check in `deinit` makes
  `reentrantReplacementStops` fail (two mutants, both killed);
- the fuzz target checks the count inside every span scope (1) and after it (0); a mutant that never changes the
  count stopped a 60 second fuzz run ("live spans 0 with one byte span alive"). A 901 second run of the fixed tree:
  10853687 runs, seed 1058111356, no crash, no model mismatch.

**A second hole, in Swift itself (Measured, 2026-12-12).** An independent adversarial review (a separate AI session,
given the code, not my conclusions) found that an actor which passes its stored `Arena` or `Pool` to an `async`
function, and replaces it in another call during that function's `await`, makes the function use freed memory. In one
probe the freed arena block was reused by a `Pool`, and a span from the dead arena read and wrote a live pool slot. The
same program with a ten line noncopyable type that owns heap memory, and no library at all, reads freed memory too
(AddressSanitizer: heap-use-after-free, on Swift 6.2.4 and 6.4.3). The cause is the same per-task check: a borrow of
actor storage that lasts across a suspension is not seen by another task. A library cannot count borrows (Assessment:
there is no hook where a borrow starts or ends), so this stays a documented rule: never pass an arena or a pool that an
actor or a global stores to an `async` function. Two `known-hole-borrowed-*` compile checks record the pattern; they
fail once the compiler refuses it. Patterns the review tried that the compiler refused or that trapped correctly: 13,
listed in the review's report (kept with the experiment, not in this repository).

**Second adversarial review (a separate AI session, on the fixed tree).** 23 patterns. Refused by the compiler or
trapped correctly: a write while a `Span` view is alive, two views at once, temporary arenas, `take()` while a span is
alive, generic and existential wrappers, `discard` outside the module, class holders, `swap` then `consume` in an actor
(trapped in `deinit`), detached tasks capturing an arena, `DispatchQueue.concurrentPerform`, and actor or global arenas
passed to nonisolated async functions in Swift 6 mode. Found: in Swift 5 language mode, or in Swift 6 mode with
`@preconcurrency import Terasering`, the compiler lets two threads share an arena (no diagnostic, or a warning), and
the cursor and the live-span count race. Measured here again: 75 to 1959 spans per run saw the other thread's writes
(Swift 6.2.4 and 6.4.3, three runs each), and on 6.4.3 neither `.treatWarning("SendingRisksDataRace", as: .error)` nor
`.treatAllWarnings(as: .error)` turned the warning back into an error (on 6.2.4 both did). Root cause: `allocate` and
the span's `init` and `deinit` write the block through a shared borrow without synchronization, which is sound only
while the compiler keeps the arena on one thread. Not changed in the code: documented as a condition of the guarantees
with a CI check, and recorded by `known-hole-preconcurrency-import`. An atomic cursor and count would close it at a cost
on every allocation; left as a decision for later.

**Third adversarial review (a separate AI session: Pool, error and edge paths, specification).** Nothing wrong in the
library's own code: pool and arena capacities from `Int.min` to `Int.max`, sizes that overflow, handles at every edge
index and generation, double free, free after reset, LIFO order and generations against SPEC 4.4 and 4.5, zero sized
element types, byte counts and alignments at the extremes, and `used` after every error, all behaved as the
specification says. All 33 vectors run. Found: Swift computes the size of an `InlineArray` of 4 GiB or more modulo
2^32 (measured here again without the library, Swift 6.2.4 and 6.4.3: `InlineArray<536870912, UInt64>` has size 0,
`InlineArray<2305843009213693953, UInt64>` size 8), while its subscript accepts the full count in release builds. With
a truthful `FullyInhabited` conformance, the arena hands out 8 bytes and the subscript writes 160 bytes past them
(AddressSanitizer: heap-buffer-overflow). Documented as a rule; recorded by `known-hole-huge-inline-array`.

**Second review (read only, a separate AI session).** It found, among others: the USAGE actor example crashed on a
reentrant call (`take()!`), a setter that let a write happen under a live `Span` view, exit tests that accepted any
failure and depended on sleeps, stale text, and claims without labels. All were fixed in this change: the example now
throws `busy`, the setter is `mutating`, the tests require the trap signal and use a handshake, the trap checks require
status 132 or 133 and have a time limit.

**Limits found while fixing (Measured).** A closure cannot capture an `ArenaSpan` of a `var` arena, and the right side
of `&&` is a closure ("lifetime-dependent value escapes its scope"; check `fail-arena-span-in-closure-of-var-arena`).
The `precondition`s are removed by `-Ounchecked`.

**Cost (Measured, Linux aarch64 container, Swift 6.2.4, Mac on AC power with Low Power Mode off; the section 9
benchmark, 100000000 iterations, both builds made in the same container and run alternately, 7 rounds, mean).**

| Variant | 0.3.0 | this change | this change without the check in `reset()` |
| :-- | --: | --: | --: |
| `scratch-terasering-safe` | 1.01 ns | 0.84 ns (0.83 in a second session) | 1.79 ns |
| `scratch-terasering-unsafe` | 0.83 ns | 0.99 ns (0.99) | 0.83 ns |
| `handles-terasering-pool` | 2.50 ns | 2.59 ns (2.51) | 2.49 ns |

All variants `BENCH VALID` (no allocation per iteration) and all checksums right. Reading:
- Unsafe mode costs about 0.16 ns more per iteration because `reset()` now checks the live-span count, and this loop
  resets every iteration. Measured: without that check the unsafe loop is back at 0.83 ns.
- Safe mode got faster than in 0.3.0 in this loop. Without the `reset()` check it got two times slower. The code of the
  safe loop did not change between those two builds, so timings at this scale depend on how the optimizer arranges the
  loop, not only on the work it does (Assessment, not verified by disassembly). Treat differences below about 20 % in
  this benchmark as unexplained.
- The pool did not change (within the run-to-run spread).

**Verification of the fix tree (Measured, 2026-12-12, commit df15aab; repeated on be7a65c after the three reviews, with 30 compile checks, same results).** `scripts/verify.sh --linux`: PASS (no
dashes, hook tests, 77 tests on macOS with Swift 6.2.3, and in a `swift:6.2` container (6.2.4): AddressSanitizer with
77 tests, zero reference counting check, 28 compile checks (30 on be7a65c), 60 second fuzz run). Swift 6.4.3
container: AddressSanitizer with 77 tests, zero reference counting check and 28 compile checks (30) PASS; release tests 73 (the 4 exit
tests of debug assertions are debug only). Mutants of the two new checks (in `reset()` and in `deinit`): each made its
signal-based test fail.

## 13. Swift 6.4 minimum, checks that survive -Ounchecked, and the InlineArray size check (0.5.0, 2026-12-12)

**Checks under -Ounchecked (Measured, Swift 6.4.3, macOS arm64 and Linux aarch64 container).** Two new compile checks
are built with `-Xswiftc -Ounchecked`, which applies to every module, the library included:
`trap-ounchecked-index` (an index past an `ArenaSpan`) and `trap-ounchecked-global-reentrancy` (a `reset()` of a
`@MainActor` arena while another task's span is alive). Both trap (status 133 on arm64). Mutants that put back the
`precondition`: the index program printed "read past the span: 0" with status 0, and the reentrancy program printed
"first span read back: 99", the byte another allocation wrote after the reset. So before this change, `-Ounchecked`
removed both protections; now they stay, because the checks call `fatalError` through `teraseringTrap`.

**InlineArray of 4 GiB or more (Measured, Swift 6.4.3 on macOS).** A probe printed, for
`W = InlineArray<536870912, UInt64>` (4 GiB) and `N = InlineArray<1, W>`:

| Build | `MemoryLayout<W>.size` written for the concrete type | the same read in generic code | `W.hasValidLayout` |
| :-- | --: | --: | :-- |
| debug | 0 | 4294967296 | true |
| release | 0 | 0 | false |

`Arena.allocate` reads the size in the same place as `hasValidLayout`, so the two always agree: in release the type is
refused (`invalidArgument`); in debug the size is right and a request that large does not fit (`full`). The
`ok-huge-inline-array-refused` check (release) prints "huge refused, wrapped refused, small 4 values sum 10". Mutant:
with the size comparison replaced by `true`, it printed "huge ACCEPTED, wrapped ACCEPTED". The tests
`InlineArrayLayoutTests` run in debug and release in CI.

**Cost of the change (Measured, Linux aarch64 container on an Apple M1, Swift 6.4.3, Mac on battery with Low Power
Mode off; the section 9 benchmark, 100000000 iterations, both builds made in the same container and run alternately,
7 rounds, mean).** A is `main` at 0.4.0 plus documentation, B is this change.

| Variant | A (0.4.0) | B (0.5.0 change) |
| :-- | --: | --: |
| `scratch-terasering-safe` | 0.813 ns | 0.815 ns |
| `scratch-terasering-unsafe` | 0.836 ns | 0.837 ns |
| `handles-terasering-pool` | 2.530 ns | 2.522 ns |

No difference beyond the run-to-run spread; checksums right in both. The unsafe loop of 0.4.0 took 0.99 ns on Swift
6.2.4 (section 12) and 0.84 ns here on 6.4.3; the toolchain and the power state both differ, so this is not a
measured effect of the toolchain.

**Verification (Measured, 2026-12-12).** `scripts/verify.sh --linux`: PASS (no dashes, hook tests, 79 tests on macOS
with Swift 6.4.3, 7 doc examples, and in a `swift:6.4.3` container: AddressSanitizer, zero reference counting check,
31 compile checks, 60 second fuzz run). Release tests on macOS: 75. `Lifetimes` is still an experimental feature in
6.4.3: without `.enableExperimentalFeature("Lifetimes")` the library does not build ("a method cannot return a
~Escapable result").

## 14. Swift 5 mode refused, and a command plugin for `@preconcurrency import` (for 0.5.1, 2026-12-12)

**Swift 5 language mode (Measured, Swift 6.4.3, macOS and Linux aarch64 container).** `Arena`, `Pool` and `ArenaSpan`
are marked `@available(swift, introduced: 6.0, message: ...)`. A client package with `swiftLanguageModes: [.v5]` gets
"'Arena' is unavailable in Swift: Terasering needs Swift 6 language mode: ..." (`fail-swift-5-language-mode`).
Mutant: with the three attributes removed, the same client built with status 0, so before this change Swift 5 mode
clients compiled and lost the thread checks. Clients in Swift 6 mode are not affected (all other checks and tests).

**`terasering-check` (Measured, same toolchains).** `scripts/check-plugin.sh` builds a client that depends on this
repository and has three spellings of the import (`@preconcurrency import Terasering`,
`@preconcurrency public import struct Terasering.Arena`, extra spaces) plus one commented line: the plugin failed
with exactly 3 errors, each with file and line. With that file removed it printed `terasering-check: PASS`. Swift's
regex `\b` follows Unicode word rules, under which `Terasering.Arena` is one word, so the first version of the pattern
missed the second spelling; the boundaries are now written out. Pattern cases checked by hand: it matches the three
spellings and does not match `import TeraseringExtras`, `import Foundation`, `@preconcurrencyX`, `reimport` or a plain
`import Terasering`.

**Verification (Measured, 2026-12-12).** `scripts/verify.sh --linux`: PASS (no dashes, hook tests, tests, plugin check
and doc examples on macOS with Swift 6.4.3; in a `swift:6.4.3` container: AddressSanitizer, zero reference counting
check, 32 compile checks, plugin check, 60 second fuzz run).

## 15. Built-in alternatives: `withTemporaryAllocation` and a reused `Array` (2026-12-13)

**Question.** Swift 6.4 added scoped temporary memory (SE-0524). How does it compare with the arena on the scratch
loop of section 9, and how does the usual "reuse the array" advice compare? Two variants were added to `Bench`:
`scratch-temporary-allocation` (two nested `withTemporaryAllocation(of:capacity:)` scopes per iteration, each with an
`OutputSpan`) and `scratch-array-reuse` (two arrays made once, `removeAll(keepingCapacity: true)` and `append` per
iteration). Both print the same checksum as the other scratch variants.

**Command.** `podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.4.3 sh /src/scripts/bench-linux.sh 100000000 7`
(Linux aarch64 container on an Apple M1, Swift 6.4.3, Mac on battery with Low Power Mode off). Output: `BENCH VALID`.

**Allocations (Measured, counting shim, 1 and 100000 iterations).** `scratch-temporary-allocation` 103 and 103,
`scratch-array-reuse` 103 and 107: no allocation per iteration. The baselines that must allocate grew by 2 per
iteration (`scratch-malloc` 101 to 200103, `scratch-array` 102 to 200100, `scratch-class-escaping` 103 to 200105).

**Time (Measured, 7 rounds, mean, with min and max).**

| Variant | Mean | Min | Max |
| :-- | --: | --: | --: |
| `scratch-class-nonescaping` (removed by the optimizer) | 0.033 ns | 0.030 | 0.038 |
| `scratch-temporary-allocation` | 0.357 ns | 0.351 | 0.362 |
| `scratch-terasering-safe` | 0.816 ns | 0.813 | 0.820 |
| `scratch-terasering-unsafe` | 0.848 ns | 0.837 | 0.894 |
| `scratch-array-reuse` | 15.48 ns | 15.42 | 15.63 |
| `scratch-malloc` | 17.86 ns | 17.71 | 18.37 |
| `scratch-array` | 74.89 ns | 65.59 | 98.34 |
| `scratch-class-escaping` | 127.8 ns | 124.6 | 132.7 |
| `handles-terasering-pool` | 2.525 ns | 2.500 | 2.598 |
| `handles-hand-written-array` | 3.032 ns | 3.009 | 3.072 |

Individual runs (s, for 100000000 iterations):
- scratch-array-reuse: 1.5449, 1.54844, 1.54373, 1.54977, 1.54268, 1.54223, 1.56328
- scratch-temporary-allocation: 0.0351415, 0.0355263, 0.0358214, 0.0357525, 0.035651, 0.0358858, 0.0362091
- scratch-terasering-safe: 0.0820386, 0.0812969, 0.0817428, 0.0814998, 0.0815873, 0.0815578, 0.0817575
- scratch-terasering-unsafe: 0.0893698, 0.0838516, 0.0839541, 0.0838752, 0.0839105, 0.0837259, 0.0851903

**Reading.**
- For a buffer that lives in one scope, `withTemporaryAllocation` was about 2.3 times faster than the arena here, with
  no allocation. docs/CHOOSING.md therefore puts it before the arena.
- The reused array allocated nothing per iteration but took 15.5 ns, close to `malloc`: each `removeAll` and `append`
  checks capacity and uniqueness (Assessment, not verified by disassembly). In the gateway (section 12) a reused
  `[UInt8]` was faster than the arena. The order depends on the work.
- Not measured: `withTemporaryAllocation` with a large capacity, where it may use the heap.

## 16. Initialized allocation, `ArenaValues` and `ArenaElement` (0.5.4, 2026-12-13)

**Machine.** Apple M1, macOS 26.5, Swift 6.4.3, on battery (54% to 47%), Low Power Mode off.

**Gates (Measured).** `sh scripts/test.sh`: 86 tests passed (branch alone); release build with `-enable-testing`: 82
passed. `sh scripts/check-safety-compile.sh`: 43 PASS on the branch alone. `ok-huge-inline-array-refused-initialized`
printed "optional refused, nested refused, zeroed refused, zeroed nested refused, count 2^32 refused, used 0, small ok".

**Why not any `BitwiseCopyable` (Measured, -O).** The compiler treats types that contain an `InlineArray` of 4 GiB or
more as `BitwiseCopyable` and reports a wrong size: `Optional<InlineArray<536870912, UInt64>>` and
`(UInt8, InlineArray<536870912, UInt64>)` have size 1. No generic check can tell such a size from a right one, so the
initializing path takes `ArenaElement` types only, and tuples are refused at compile time.

**Source compatibility (Measured against 0.5.2).** Relaxing `ArenaSpan` itself broke an extension that used
`Element.hasValidLayout` and a generic function that relied on the inferred `FullyInhabited` requirement. With
`ArenaSpan` as a type alias of `ArenaValues`, both compile (`ok-arena-span-source-compatible`).

**Type identity (Measured, -Onone and -O).** `InlineArray<4294967297, UInt8>.self` passed generically is `==`
`InlineArray<1, UInt8>.self`. Unspecialized code cannot see the real count, so in a debug build `allocate(_:count:)`
accepts a count of 2^32 or more (`known-hole-inline-array-count-of-2-to-the-32`).

**Mutants.** Each new guard removed or weakened alone (9 mutants: the layout guards of both new methods, the `Optional`
and `InlineArray` conformances, the zeroing, the initialization, the protocol of each method, the alias constraint)
made a compile check or test fail. Not caught: removing only the "optional at least as large as the wrapped type" part,
because the only type that would show it, `InlineArray<4294967295, UInt8>`, crashes the compiler's mangler.

**Timing (Measured, release, 3 runs, ns per allocate plus reset, `UInt64` elements).**

| Count | Uninitialized | Zeroed | Repeating 0 | `Bool` repeating (8 times the count) |
| --: | --: | --: | --: | --: |
| 16 | 0.66 | 2.84 | 2.84 | 3.02 |
| 256 | 0.66 | 22.3 | 22.3 | 22.7 |
| 4096 | 0.66 | 334 to 423 | 334 to 427 | 345 to 426 |

The cost grows with the size, and the uninitialized path is unchanged.

## 17. `ArenaBank`: one arena per task (0.5.4, 2026-12-13)

Swift 6.4.3, macOS, Apple M1, on battery. `sh scripts/check-safety-compile.sh`: the six `*arena-bank*` checks pass
(use after `giveBack`, `giveBack` while a span is alive, a span returned from `withArena`, the lent arena captured by
a task, a taken arena used in two tasks: all refused; 32 tasks on one bank with a span across an `await`: 0 damaged).
`sh scripts/test.sh --filter ArenaBank`: 13 tests pass, debug and release; `stressManyTasks` (64 tasks, 200 rounds
each) and `stressManyThreads` (16 threads, 2000 rounds each) saw no arena out twice and no changed pattern. Mutants:
handing the same arena twice, no reset on return, no limit check, no return after a throw, no return count: each fails
the tests; `giveBack` borrowing instead of consuming fails two compile checks. Not measured: the speed of `take` and
`giveBack`.

## 18. Optimizer watch and allocation counting recipes (2026-12-13)

**Optimizer watch (Measured, Linux aarch64 container on an Apple M1, Swift 6.4.3, on battery).**
`sh scripts/optimizer-watch.sh` (validity step of section 9 only: the malloc counting shim, 1 and 100000 iterations):
`scratch-malloc`, `scratch-array`, `scratch-class-escaping` and `handles-class-escaping` allocate 2.00 per iteration;
both Terasering scratch variants, the pool, the hand-written array, the reused array and `withTemporaryAllocation`
allocate 0.00; the two class-nonescaping variants 0.00 (allocation removed by the optimizer, information only). All
checksums right. Mutant: swapping the roles of `scratch-malloc` and `scratch-array-reuse` made it report "started
allocating" and "stopped allocating" and exit 1.

**Allocation counting recipes for docs/MEASURING.md (Measured, a test program with one heap String per iteration).**
Linux (swift:6.4.3 container): `LD_PRELOAD` of `tools/malloc-count` gave 94 and 1094 at 1 and 1001 iterations. macOS
26.5, Command Line Tools only: `MallocStackLoggingNoCompact=1 leaks --fullStackHistory --outputGraph=... --atExit` then
`malloc_history <graph> -allEvents | grep -c '^ALLOC'` gave 370 and 1369 at 1 and 1000 iterations. With
`MallocStackLogging=1` or without `--fullStackHistory`, both runs gave the same count (139, 138): freed allocations are
not kept. `xctrace` not verified (needs Xcode).

**Compile check `ok-standard-span-views` (Measured, Swift 6.4.3, macOS and Linux): PASS.**

## 19. Cost of an atomic arena cursor (2026-12-13)

**Question.** A client that opts out of the compiler's thread checks (`@preconcurrency import Terasering`) can let two
threads allocate from one arena. What would an atomic cursor and live-span count cost?

**Prototype** (branch `agent/d2`, not merged): the two header words as `Atomic<Int>` (Synchronization module), the
cursor moved by a relaxed compare and exchange loop (offsets as in the specification), the count changed by a relaxed
add and a releasing subtract.

**Command.** `podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.4.3 sh /src/experiments/atomic-arena/bench-ab-linux.sh 100000000 7`
on the prototype branch (Linux aarch64 container on an Apple M1, Swift 6.4.3, on battery, Low Power Mode off). Both
builds come from the same tree, with and without the experiment flag, run alternately. Checksums right, no allocation
per iteration in either build.

| Variant (ns per iteration, 7 rounds) | Current mean (min..max) | Atomic mean (min..max) |
| :-- | --: | --: |
| `scratch-terasering-safe` | 0.832 (0.816..0.844) | 20.997 (20.456..21.158) |
| `scratch-terasering-unsafe` | 0.855 (0.836..0.860) | 4.285 (4.217..4.316) |
| `handles-terasering-pool` (unchanged) | 2.560 (2.502..2.695) | 2.564 (2.509..2.697) |

On macOS (inline atomic instructions instead of Linux's outline calls) the atomic build was also several times slower
(safe 26.6 ns against 2.3 ns; noisy, timed with process start).

**Stress** (8 tasks, 800000 spans, `@preconcurrency import`): the current arena gave 590249 to 633786 overlapping
spans, 679 to 1370 spans with another task's writes, and a final live-span count of -4 to 29 (3 runs each on macOS and
Linux). The atomic build gave 0 overlaps, 0 foreign writes, an exact `used` and a count of 0.

**Reading (Assessment).** Atomics close the hole, but make a safe allocation cost more than `malloc` did in section 15.
The library keeps the plain cursor; the condition stays Swift 6 mode without `@preconcurrency import`, checked by the
`terasering-check` plugin.

## 20. `ChainedArena` fast path (0.5.5, 2026-12-13)

Swift 6.4.3, Bench, release. Per iteration: reset, then 2 requests (8 and 16 bytes).

- Linux container (aarch64, 6 CPUs, podman on an Apple M1, AC power), `sh scripts/bench-linux.sh 50000000 3`, runs 1
  and 2: `scratch-terasering-safe` (Arena) 0.0425 to 0.043 s; `scratch-terasering-chained` (fits in the first block:
  fast path only) 0.098 s; `scratch-terasering-chained-every-iteration` (the second request moves to a kept block
  each iteration: the not-inlined path) 0.195 s. The third run was slower for every variant (VM noise) and is not
  quoted. Validity: the malloc counts for 1 and 100000 iterations are equal for both chained variants (BENCH VALID).
- macOS, Apple M1, 200000000 iterations, AC power: Arena safe 0.181 to 0.183 s, chained 0.381 to 0.386 s, chained
  every iteration 0.795 to 0.819 s.
- Reading (Assessment): the fast path is about 1 ns per iteration slower than Arena here: reset writes 4 header words
  instead of 1, and the bump compares addresses against the block end. A first version that stored its settings next
  to the header pointer (41 bytes) was about 10 times slower than Arena because each borrow copied the struct; the
  type now stores one pointer.
- Zero reference counting: `sh scripts/check-zero-arc.sh` (Linux container) PASS for the `chained` mode: equal counts
  for 1 and 100000 iterations, no retain, release or allocation entry point in the hot function.
- Mutants: 12, each caught by a compile check or a test (reset not `mutating`, an immortal span, wider element
  constraints, `@unchecked Sendable`, no trap in `reset` or `deinit`, `precondition` under `-Ounchecked`, chaining into
  the current block, `@unsafe` on `allocate`, state changed before a failing block request).

## 21. Embedded Swift, 32-bit, and memory from the caller (0.5.5, 2026-12-13)

**Command.** `sh scripts/check-embedded.sh` and `sh scripts/check-embedded.sh -Onone` (Swift 6.4.3 from swift.org,
macOS 26.5, Apple M1 on AC power, node 24.13.0). Both print `EMBEDDED: PASS`.

**Measured.** Library and smoke program compile with strict memory safety and warnings as errors for
arm64-apple-none-macho, aarch64-none-none-elf, riscv64-none-none-eabi, armv7em-none-none-eabi, armv6m-none-none-eabi
and riscv32-none-none-eabi (compile only). The smoke program runs and passes on arm64-apple-macos (Embedded, 64-bit)
and on wasm32 in node (32-bit, with an allocator that fills blocks with 0xAB); three trap builds (span index,
`Arena.reset` and `ChainedArena.reset` through a global while a span is alive) stop with status 133 on both, at -Osize
and -Onone. At -Osize no trap message is printed; at -Onone it is. Mutants of the reset and index checks, of the region
alignment padding (Arena, Pool), of the header zeroing (Arena region and ChainedArena blocks, on wasm32) and of a
`deinit` that frees caller memory each make a check fail. `./scripts/verify.sh --linux` (ASan, zero reference counting,
compile checks, fuzz) passes with the new `ownsBlock` field. Not measured: code size, real microcontrollers.

**Speed with the `ownsBlock` field (Measured).** `sh scripts/bench-linux.sh 50000000 3` in the swift:6.4.3 container
(aarch64, Apple M1; AC power at the start, battery by the end), 0.5.4 and 0.5.5 alternated, 2 rounds each, seconds per
50000000 iterations: `scratch-terasering-safe` 0.0418 to 0.0426 (0.5.4) and 0.0419 to 0.0429 (0.5.5);
`scratch-terasering-unsafe` 0.0428 to 0.0436 and 0.0430 to 0.0436; `handles-terasering-pool` 0.1249 to 0.1271 and
0.1246 to 0.1269. No difference beyond run to run noise. BENCH VALID for all four runs.

## Not shown

- Platforms examined: aarch64 Linux, x86_64 Linux and arm64 macOS. Not examined: Windows (unsupported), Android and WASI (the platform import exists, but nothing was built or run there), 32-bit targets. Swift 6.4.3 was tested for tests, call counts and disassembly, not for timing or perf. Timing and perf were measured on aarch64 only.
- The counting shim does not run on macOS, so the dynamic counts exist for Linux only.
- Debug builds were not examined for call counts. Only `-c release`.
- Safe mode timing was measured on aarch64 Linux only (battery with Low Power Mode on in section 8, AC power in section 10), not on x86_64 or macOS. Its x86_64 counts are only in the CI log.
- Strict memory safety: the library target is built with `.strictMemorySafety()` and has no warnings. The expressions that the compiler flagged were marked `unsafe` mechanically, from the compiler's positions (49 at 0.2.0 by the compiler's count; section 11 gives a command that counts them), and `Arena` and `Pool` are marked `@safe`. Those markers are statements by the author, read by independent AI reviewers (STABILITY.md, row 9) but not by a person.
- The benchmark in section 9 ran on aarch64 Linux, on battery power and again on AC power (section 10), with 3 runs per variant. It was not run on x86_64 or on macOS. The class and `Array` variants measure what one plausible way of writing the loop costs, not the best possible hand-optimized version.
- `@inlinable` makes the bodies of the hot methods part of the module interface for clients (a source-compatibility
  commitment). That is a design cost of build B. The library has no stable binary interface requirement yet (Assessment).
- Non-hot paths (`init`, `ScopeGuard`) do allocate or reference count, by design.
- 0.3.0 renamed methods and changed `PoolHandle` and `Pool.free`. Sections 1 to 10 were measured with the 0.2.0 names; the hot paths are the same code (section 11 re-runs the zero reference counting check).
