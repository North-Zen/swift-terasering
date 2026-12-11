# Results: zero reference counting in the hot path

Labels: Measured (run here, output seen), Hypothesis, Assessment. Date: 2026-12-11.
This covers SPEC.md section 7, item 3 (guarantees 5.1 and 5.2) for this Swift implementation.

## Setup

| Item | Value |
| :-- | :-- |
| Linux toolchain | `docker.io/library/swift:6.2`, Swift 6.2.4 (swift-6.2.4-RELEASE), target aarch64-unknown-linux-gnu |
| Linux kernel (Podman VM) | Linux 6.17.7-300.fc43.aarch64 |
| perf image | `localhost/arcgc-prof` (Swift 6.2.4, perf 6.8.0-155 from `/usr/lib/linux-tools-6.8.0-155/perf`), run with `--privileged` |
| macOS | 26.5, Apple Swift 6.2.3 (swiftlang-6.2.3.3.21), arm64-apple-macosx26.0 |
| Build | `swift build -c release --product HotLoop` (library and harness in one package) |
| Harness | `Sources/HotLoop/main.swift`: `hot(iterations:arena:pool:)`, `@inline(never)`. Per iteration: `arena.reset`, 2 `arena.alloc`, 2 stores and loads, 2 `pool.allocate`, 1 `pool.set`, 2 `pool.get`, 2 `pool.free` |
| Counting shim | `tools/arc-shim/shim.c`, LD_PRELOAD, counts `swift_retain`, `swift_release`, `swift_bridgeObjectRetain/Release`, `swift_allocObject`, `swift_slowAlloc` |

Commands (from the repository root):

```
podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.2 sh /src/scripts/zero-arc-linux.sh
podman run --rm --privileged -v "$PWD":/src:ro localhost/arcgc-prof sh /src/scripts/perf-linux.sh
swift build -c release --product HotLoop && otool -tV .build/release/HotLoop     # macOS disassembly
```

## 1. Call counts (Measured)

Checksums are correct by hand calculation (5i + 2 per iteration, 24999950000 for 100000 iterations), so the loop did
the intended work and no error path ran.

| Iterations | retain | release | bridgeRetain | bridgeRelease | allocObject | slowAlloc |
| --: | --: | --: | --: | --: | --: | --: |
| 1 | 0 | 3 | 1 | 6 | 1 | 0 |
| 100000 | 0 | 3 | 1 | 6 | 1 | 0 |

The counts do not change between 1 and 100000 iterations, so the cost per iteration is zero for every counted call.
The nonzero constants are start-up work by the runtime and the harness (argument handling, `print`).

**Verdict (Measured): PASS.** Zero retain, release and allocObject per iteration inside the loop, on Linux aarch64, Swift 6.2.4.

Limits of this check: the shim sees only calls that go through the dynamic symbol table (code in the executable calling
the runtime library). Calls made inside the runtime library are not seen. That is why checks 2 and 3 exist.

## 2. Disassembly (Measured)

Hot function `$s7HotLoop3hot10iterations5arena4pools6UInt64VSi_10Terasering5ArenaVzAH4PoolVySiGztF`.

- Linux aarch64 (`objdump -d`): 140 instruction lines. 10 `bl` instructions: 2 x `Arena.alloc`, 2 x `Pool.allocate`,
  2 x `Pool.get`, 1 x `Pool.set`, 2 x `Pool.free` (Pool calls via the generic entry points), and 1 x
  `__swift_instantiateConcreteTypeFromMangledName` (a cached metadata lookup for `Pool<Int>`). No branch to a
  named symbol other than these (no tail calls). No mention of `swift_retain`, `swift_release`, `swift_allocObject`,
  `swift_bridgeObject*`, `swift_slowAlloc` or `swift_beginAccess`.
- macOS arm64 (`otool -tV`): 144 instructions, the same 10 calls, none to retain, release or alloc.
- Static scan of all 92 Terasering functions in the Linux binary: the only branch targets that are allocation or
  reference counting are `posix_memalign` (in the two `init` functions, creation only), and
  `swift_retain`, `swift_release`, `swift_release_n` inside `ScopeGuard` (it holds a closure; it is not used in the hot
  path). `Arena.alloc`, `Pool.allocate`, `free`, `get`, `set`, `reset` contain none. `swift_willThrowTypedImpl` appears
  on the throwing paths only; those paths did not run in the loop (checksum check above).
- This is presence of call sites, plus the dynamic counts above. It is not a proof for other targets or compilers.

## 3. perf (Measured, indicative)

`perf record -e cpu-clock -F 499`, 300000000 iterations, 6672 samples, self time by symbol:

| Share | Symbol |
| --: | :-- |
| 16.4 % | `Pool.slot(of:)` (handle check) |
| 15.4 % | `hot` |
| 14.2 % | `Pool.allocate` |
| 11.2 % | `Arena.alloc` |
| 11.1 % | `Pool.free` |
| 8.2 % | `memcpy@plt` |
| 4.5 % | `Pool.set` |
| 2.7 % | `Pool.get` |
| 2.5 % | runtime value witness `initializeWithTake` for `UInt` |
| 1.0 % | `__swift_instantiateConcreteTypeFromMangledName` |

No `swift_retain`, `swift_release`, `swift_allocObject` or `malloc`/`free` symbol appears in the top entries.
The remaining entries are unnamed addresses (about 12 % in total, in the range 0xa1940 to 0xa1988, which I did not
resolve) and entries below 1 %. Shares are sample shares, not rates.

## 4. A finding that is not about reference counting (Measured, then Hypothesis)

Measured: `Pool<Int>` is not specialized when called from another module in this build. The profile shows
`memcpy@plt` and a runtime value-witness function (generic code that copies the element through type metadata),
and the hot function calls the generic entry points. So the loop is free of reference counting but pays for generic dispatch.

Hypothesis: making the public `Pool` and `Arena` methods `@inlinable` (which requires the stored properties to be
`@usableFromInline`) would let the compiler specialize and inline them. Not tried, not timed. No throughput claim is made here.

## Not shown

- Throughput was not timed in a controlled setting. perf shares are only indicative.
- Only aarch64 Linux and arm64 macOS were examined. x86_64 and Swift 6.4.3 were not tested.
- The counting shim does not run on macOS, so the dynamic counts exist for Linux only.
- Debug builds were not examined. Only `-c release`.
- Non-hot paths (`init`, `ScopeGuard`) do allocate or reference count, by design.
