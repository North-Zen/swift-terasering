# Results: zero reference counting in the hot path

Labels: Measured (run here, output seen), Hypothesis, Assessment. Date: 2026-12-11.
This covers SPEC.md section 7, item 3 (guarantees 5.1 and 5.2) for this Swift implementation.

Two builds were measured. **Build A** (commit `ce2de1f`): public methods not inlinable, so `Pool` and `Arena` are
called through the module boundary. **Build B** (the commit that follows it): the hot methods are `@inlinable` and the
stored properties `@usableFromInline`, so the compiler can specialize and inline them into the caller. The ARC
result is the same for both. Sections below say which build each number belongs to.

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

GitHub Actions run 48745621749 (https://github.com/North-Zen/swift-terasering/actions/runs/48745621749), runner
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

## Not shown

- Platforms examined: aarch64 Linux, x86_64 Linux and arm64 macOS. Not examined: Windows (unsupported), Android and WASI (the platform import exists, but nothing was built or run there), 32-bit targets. Swift 6.4.3 was tested for tests, call counts and disassembly, not for timing or perf. Timing and perf were measured on aarch64 only.
- The counting shim does not run on macOS, so the dynamic counts exist for Linux only.
- Debug builds were not examined. Only `-c release`.
- `@inlinable` makes the bodies of the hot methods part of the module interface for clients (a source-compatibility
  commitment). That is a design cost of build B. The library has no stable binary interface requirement yet (Assessment).
- Non-hot paths (`init`, `ScopeGuard`) do allocate or reference count, by design.
