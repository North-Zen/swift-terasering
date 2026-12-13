# Changelog

All notable changes are listed here. The format follows Keep a Changelog. Versions follow semantic versioning once a
release is tagged. Before 1.0.0 the public API may change in any minor version.

## 0.5.5 (2026-12-13)

Additive: code written against 0.5.4 compiles unchanged. Neither new feature changes the meaning of SPEC.md.

### Added

- `ChainedArena`, an arena that grows: when a request does not fit, it chains a new block (twice the size of the one
  before, up to `maximumBlockCapacity`, and at least the request; `maximumCapacity` limits the total and gives `full`).
  Blocks never move, so earlier spans stay valid. Safe mode only, with the same methods and element rules as `Arena`
  (`allocate`, `allocate(repeating:)`, `allocateZeroed`, `allocateBytes`) and the same spans and live-span traps.
  `reset()` keeps every block; `reset(keepingCapacity: false)` keeps only the first. Outside the specification:
  `Arena` still has a fixed capacity. docs/USAGE.md, "When the size is not known in advance".
- `Arena(region:)` and `Pool(capacity:region:)` (both `@unsafe`): an arena or a pool over memory the caller provides,
  so the library obtains no memory at all (a target without a heap, a static buffer). The start is aligned for you;
  the region must outlive the arena or pool, which never releases it. `Pool.regionByteCount(capacity:)` gives a size
  that always fits. docs/USAGE.md, "Without a heap".
- Embedded Swift: the library builds in Embedded mode, and on bare metal without a C library module it declares
  `posix_memalign` and `free` itself (experimental feature `Extern`, enabled in Package.swift).
  `scripts/check-embedded.sh` compiles for six bare metal targets (64-bit and 32-bit) and runs a smoke program, with
  trap builds, on arm64 macOS and on wasm32 in node; it runs in `./scripts/verify.sh` and in the macOS CI job.
  `ArenaBank` is not part of an Embedded build (no `Mutex` there).

### Changed

- `Arena` and `Pool` store whether they own their block (one byte; on 64-bit the stride of `Arena` goes from 16 to
  24 bytes and that of `Pool` from 56 to 64).
- `ArenaBank.giveBack` never keeps an arena over caller memory as a spare.
- `ChainedArena` blocks have all 16 header bytes initialized also where `Int` is 4 bytes.

## 0.5.4 (2026-12-13)

Additive: no existing API changes meaning, and code written against 0.5.3 compiles unchanged
(`ok-arena-span-source-compatible`).

### Added

- `ArenaBank`: spare arenas for work in several tasks or threads, one arena per caller. `withArena { arena in ... }`
  (also `async`) moves an arena out to the closure and back, reset, also when the closure throws; `take()` and
  `giveBack(_:)` are the two steps on their own. Optional `limit` (throws `ArenaBankError.exhausted`, never waits).
  `Arena` stays without a lock; a `Mutex` from the toolchain's `Synchronization` module guards only the bank's list of
  spares. See docs/USAGE.md, "Several tasks or threads".
- `Arena.allocate(repeating:count:)`: every value is set before the span is returned, so element types with invalid
  bit patterns can be used: `Bool`, enums, optionals and structs of them. They conform to the new protocol
  `ArenaElement` (the library conforms `Bool`, the numeric types, `Optional` and `InlineArray`; a type of your own needs
  one line). Costs time in proportion to the size, only for callers of this method.
- `Arena.allocateZeroed(_:count:)` for `FullyInhabited` types.
- `ArenaValues<Element: BitwiseCopyable>`, the span type; `ArenaSpan<Element: FullyInhabited>` is now a type alias of
  it, so code written against `ArenaSpan` compiles unchanged.
- `scripts/optimizer-watch.sh`: for one or more Swift container images, runs only the validity step of the baseline
  benchmark and fails if a baseline that must allocate stopped allocating or a Terasering variant started allocating.
  `scripts/bench-linux.sh` gained `BENCH_VALIDITY_ONLY=1`. CONTRIBUTING.md: run it for each new Swift release.
- docs/MEASURING.md: how to find out whether allocation is your cost before adopting the library (Linux
  `tools/malloc-count`, macOS `malloc_history`), linked from docs/CHOOSING.md.
- docs/SWIFT-PLATFORM.md: what would be compared if Swift adds an arena, and the two outcomes.
- Compile checks (50 in all): 11 for initialized allocation, 6 for `ArenaBank`, and `ok-standard-span-views` (code
  that uses `span` and `mutableSpan` depends only on the standard `Span` and `MutableSpan`).

### Security

- Found: in a debug build, `allocate(_:count:)` accepts an `InlineArray` with a count of 2^32 or more and hands out a
  region of the wrong size (since 0.5.0; release builds refuse it). The Swift run time treats such a type as the one
  with the count modulo 2^32, so no library check can see it. Rule: never use such a count
  (`known-hole-inline-array-count-of-2-to-the-32`). Counts below 2^32 are refused in every build.

### Reported upstream

- The use-after-free of a noncopyable value borrowed from an actor across an `await` (`known-hole-borrowed-*`):
  swiftlang/swift#95425. The `InlineArray` size wrap: a comment on swiftlang/swift#88550.

### Measured, not adopted

- An atomic arena cursor and live-span count (RESULTS.md, section 19) would close the sharing hole of a client that
  uses `@preconcurrency import`, but made a safe-mode allocation about 25 times slower (0.83 to 21.0 ns per
  iteration), more than `malloc`. The `terasering-check` plugin remains the protection.

## 0.5.3 (2026-12-13)

### Fixed

- On targets where `Int` is 4 bytes (32-bit), `Arena` left the live-span count in its block header uninitialized:
  only the first 8 of the 16 header bytes were zeroed, and the count lives at byte 8. Depending on what the block
  held before, `reset()` or the end of the arena could trap although no span was alive, or the count could wrap.
  The whole header is now zeroed whatever the size of `Int`. Measured on wasm32 with a heap that fills new memory
  with 0xAB: the old code failed the live-span check, the new code passes. On 64-bit targets nothing changes.

## 0.5.2 (2026-12-13)

No change to the library code; documentation and benchmark only.

### Documentation

- docs/CHOOSING.md: which tool to pick, step by step (measure, the optimizer, `withTemporaryAllocation`, a reused
  `Array`, then `Arena` or `Pool`), and when not to use Terasering.
- RESULTS.md section 15: the scratch loop with SE-0524 `withTemporaryAllocation` (0.36 ns per iteration, faster than
  the arena's 0.82 ns) and with a reused `Array` (15.5 ns), both without allocation per iteration.
- `Bench` has the variants `scratch-temporary-allocation` and `scratch-array-reuse`.

## 0.5.1 (2026-12-12)

### Fixed

- A client in Swift 5 language mode no longer compiles against the library: `Arena`, `Pool` and `ArenaSpan` are
  marked `@available(swift, introduced: 6.0)`. In that mode the compiler does not stop two threads from sharing an
  arena or a pool, which the guarantees always required (docs/SAFETY.md, "Conditions for the guarantees"). Measured:
  `fail-swift-5-language-mode`; without the attribute the same client compiled.

### Added

- Command plugin `terasering-check` (product `TeraseringCheck`): `swift package terasering-check` fails with the
  file and line of every `@preconcurrency import Terasering` in the client package. The compiler accepts that import,
  and it switches off the thread checks. Tested by `scripts/check-plugin.sh` (macOS and Linux, in CI).
- Compile checks accept a `// swift-language-mode:` line.
- `scripts/use-swift-6.4.sh` finds toolchains without a glob, so it also works when sourced from zsh.

## 0.5.0 (2026-12-12)

### Changed (breaking)

- The minimum is Swift 6.4 (`swift-tools-version: 6.4`); older toolchains refuse the package. CI runs Swift 6.4.3 on
  Linux (x86_64, aarch64) and macOS (installed from swift.org, signature checked).
- `FullyInhabited` has a requirement, `static var hasValidLayout: Bool`, with a default of `true`. Existing
  conformances keep compiling.
- The library conforms `InlineArray` to `FullyInhabited` when its element conforms. A client that wrote that
  conformance itself must remove it.

### Fixed

- The run-time checks stay in a build with `-Ounchecked`: the live-span check of `reset()` and of the end of an
  arena, and the `ArenaSpan` index checks, call `fatalError` instead of `precondition`. Measured: with `precondition`,
  a program built with `-Xswiftc -Ounchecked` read past a span and read another allocation's bytes after a `reset()`;
  now it traps (`trap-ounchecked-index`, `trap-ounchecked-global-reentrancy`).
- `allocate` refuses an `InlineArray` of 4 GiB or more with `invalidArgument`. The current Swift compiler computes the
  size of such a type modulo 2^32 in optimized code, and the arena handed out a region that small (Measured before:
  heap-buffer-overflow). The check runs where `allocate` reads the size, so both always agree (in a debug build the
  generic size was right, and the request is then refused as `full`). `known-hole-huge-inline-array` became
  `ok-huge-inline-array-refused`.

### Added

- `scripts/use-swift-6.4.sh`, sourced by the test and check scripts: on a Mac whose default Swift is older, it puts a
  Swift 6.4 toolchain from ~/Library/Developer/Toolchains or /Library/Developer/Toolchains first on PATH.
- Compile checks accept a `// build-flags:` line, passed to `swift build`.

### Documentation

- The README installs with `.upToNextMinor(from:)`: before 1.0.0 a minor version may break the API, and plain
  `from:` would accept it.

- README.md holds usage examples only. Explanations moved to docs/SAFETY.md (modes, conditions, known holes, limits),
  docs/PERFORMANCE.md (comparisons and cost) and docs/TESTING.md (evidence, tests, platforms).
- docs/SWIFT-PLATFORM.md: what Swift 6.4 offers (SE-0524, SE-0527), the allocator decision in SE-0527, and when
  to use the built in tools instead of this library.
- Every marked code example in README.md and docs/USAGE.md is built and run by `scripts/check-doc-examples.sh`
  (in `verify.sh` and the macOS CI job), and the README's `from:` version must be the latest tag. It found that the
  USAGE example of 0.4.0 wrote through spans declared with `let`, which no longer compiles; fixed.

## 0.4.0 (2026-12-12)

### Fixed

- **Memory safety: an arena stored in an actor or a global.** One call could keep a span across an `await` while
  another call to the same actor reset the arena and allocated again; the first span then read the other allocation's
  bytes, with no `unsafe` in the client, no compiler error and no trap (Measured, Swift 6.2.4 and 6.4.3, Terasering
  0.3.0). Found by using 0.3.0 in an actor based gateway (docs/RESULTS.md, section 12). Root cause: across an
  `await`, the compiler checks a span's borrow of the arena statically only for a local arena; for actor and global
  storage the check is at run time and per task, so the second task's `reset()` does not see the first task's span. Fix: the
  arena's block now counts live spans, and `reset()` and the arena's `deinit` trap while the count is not 0. The
  checks `trap-actor-reentrancy` and `trap-global-reentrancy` show that the program now stops; tests
  `reentrantResetStops` and `reentrantReplacementStops` run the same cases.

### Changed (breaking)

- `allocate(_:count:)` and `allocateBytes(byteCount:alignment:)` return `ArenaSpan<Element>` (noncopyable, with a
  `deinit` that ends the count) instead of `MutableSpan<Element>`. It has `count`, `isEmpty`, `indices`, a checked
  subscript whose setter is `mutating` (so no write happens while a borrowed `Span` is alive), and borrowed `span`
  and `mutableSpan` views. Other `MutableSpan` and `Span` members are reached through those views. A closure cannot
  capture an `ArenaSpan` declared with `let` when the arena is a `var` (for example the right side of `&&`):
  declare it with `var` or read values into locals first (docs/USAGE.md).
- Removed, as announced in 0.3.0: `alloc(size:align:)`, `allocateBytes(size:align:)`, `set(_:_:)`,
  `unsafeGet(index:)`, `unsafeSet(index:_:)`, the `AnyBitPattern` name, and `ScopeGuard`.

### Added

- `Arena.liveSpanCount`: the number of `ArenaSpan`s alive, so that an actor can check before `reset()`.

### Found, not fixable in this library

- Swift computes the size of an `InlineArray` of 4 GiB or more modulo 2^32 (Measured, Swift 6.2.4 and 6.4.3, with no
  library involved: 2^29 `UInt64` values report size 0). Conformed to `FullyInhabited`, such a type gets a few bytes
  from the arena and its subscript writes past them (AddressSanitizer: heap-buffer-overflow). Documented as a rule in
  `FullyInhabited`, README and USAGE; recorded by `known-hole-huge-inline-array`. Found by a third adversarial review.
- Safe mode needs Swift 6 language mode and no `@preconcurrency import Terasering` in the client. With either, the
  compiler lets two threads share an arena (a warning or nothing instead of an error; on Swift 6.4.3 not even
  `.treatAllWarnings(as: .error)` restores the error), the cursor and the live-span count race, and allocations
  overlap (Measured, Swift 6.2.4 and 6.4.3). Documented as a condition, with a CI check, in README and USAGE; recorded
  by `known-hole-preconcurrency-import`. Found by a second adversarial review on 2026-12-12.
- An actor that passes its stored `Arena` or `Pool` to an `async` function, and replaces or destroys it in another
  call during that function's `await`, makes the function use freed memory (AddressSanitizer: heap-use-after-free).
  The same program with a 10 line noncopyable type and no library behaves the same (Measured, Swift 6.2.4 and 6.4.3,
  with AddressSanitizer), so the hole is in Swift's
  checking of borrows across suspension points. Documented as a rule in README and USAGE, and recorded by two
  `known-hole-borrowed-*` compile checks that fail once the compiler refuses the pattern. Found by an adversarial
  review on 2026-12-12.

## 0.3.0 (2026-12-11)

Pre-1.0: the API may still change. This version is the result of an audit (docs/RESULTS.md, section 11) and makes the
API changes that are cheap now and expensive after 1.0. The 0.2.0 names still compile with a deprecation warning,
except `PoolHandle`, whose type changed. Deprecated names are removed in 0.4.0. A table of renames is in
docs/USAGE.md.

### Changed
- **Breaking:** `PoolHandle` is now `PoolHandle<Element>` (also spelled `Pool<Element>.Handle`), so a handle from a
  `Pool<Int>` cannot be given to a `Pool<Float>` (a compile error, checked).
- **Breaking (return type):** `Pool.free(_:)` returns the value the slot held (`@discardableResult`).
- Renamed, old name deprecated: `Arena.alloc(size:align:)` to `allocateOffset(byteCount:alignment:)`,
  `allocateBytes(size:align:)` to `allocateBytes(byteCount:alignment:)`, `AnyBitPattern` to `FullyInhabited`,
  `Pool.set(_:_:)` to `set(_:to:)`, `unsafeGet(index:)` to `unsafeGet(at:)`, `unsafeSet(index:_:)` to
  `unsafeSet(at:to:)`.
- `ScopeGuard` is deprecated and leaves the library in 0.4.0: it is not about allocation.
- `Arena` declares its `Sendable` conformance unavailable, so passing it where `Sendable` is required is a compile error
  (checked). A client can still override that with `@unchecked Sendable` and gets only a warning (Measured).
- Documentation: `capacity` counts data bytes only; the alignment limit of 16 is described as current; `Pool` says that
  `init` is also O(capacity); the error enums are closed (they are the specification's error names).

### Fixed
- `Pool` handle check: the index is compared as a 64-bit value, so where `Int` is 32 bits wide an index of 2^31 or more
  reports `invalidHandle` instead of trapping (found by reading; 32-bit targets are not built).

### Added
- Tests for gaps found by mutation testing and review: element types whose size, stride and alignment differ, every
  standard `FullyInhabited` conformance, the pool block layout (regions aligned and disjoint for several element types
  and capacities), the exact pool capacity bounds, stale handles after `reset` for every operation, the deprecated names,
  and the debug assertions of the unsafe accessors (exit tests). 75 tests in total.
- The conformance vector loader is strict: unknown keys, missing fields and empty cases are errors, and the total number
  of operations is checked.
- Compile checks: pointers are rejected as element types, a static arena hands out spans and refuses `reset` while one is
  alive, a handle of another element type is rejected, `Arena` is not `Sendable`, a SIMD type conforms with
  `@retroactive`, the 0.2.0 names still compile. An expected error now only counts on the line marked `rejected`
  (22 snippets).
- Fuzzing: each span must start where the offset rules say, every allocated byte is tagged and read back so that
  overlapping allocations are found, the pool runs with three element types, and `free` must return the stored value.
  The log prints the random seed.
- AddressSanitizer: leak detection is fatal, with a suppression for the toolchain's XCTest runner only, and the script
  stops when `llvm-symbolizer` is missing.
- CI: Linux aarch64 runners next to x86_64, and a job that reports public API changes since the last tag.

### Corrections to the 0.2.0 notes below
- The minimum toolchain did not change between 0.1.1 and 0.2.0 (both need Swift 6.2); support for 6.0 and 6.1 existed
  only between the two tags.
- `Arena.allocate(_:count:)` did not exist in 0.1.1, so the `AnyBitPattern` bound was not a breaking change for users
  of a released version.
- The fuzz run in CI happens on pushes to `main` and on pull requests, not on every push.

## 0.2.0 (2026-12-11)

Pre-1.0: the API may still change. See docs/STABILITY.md for what is missing before 1.0.

Breaking changes are allowed before 1.0.0. This version changes the API of `Arena` and the minimum toolchain.

### Added
- Safe mode for `Arena`: `allocate(_:count:)` and `allocateBytes(size:align:)` return `MutableSpan<T>` and
  `MutableSpan<UInt8>` values that borrow the arena. The compiler rejects `reset()` while one is alive, and client code cannot
  return a span from a function. Checked by `scripts/check-safety-compile.sh`.
- `Pool.unsafeGet(index:)` and `Pool.unsafeSet(index:_:)` (unchecked access).
- Coverage guided fuzz target (`Fuzz/Fuzz.swift`, `scripts/fuzz-linux.sh`), run in CI for 60 seconds on every push,
  including the span paths.
- `docs/STABILITY.md`: the requirements for 1.0.0 and where each one stands.
- SPEC.md revision 1 and 17 more conformance vectors (33 cases in total). Decisions only; no operation changed behavior.
- The zero reference counting check and the timing script now cover both modes.
- Baseline benchmark against `UnsafeMutablePointer`, `Array`, class instances and a hand-written free list (`Bench/`, `scripts/bench-linux.sh`, `tools/malloc-count/`), with a validity check that every baseline really allocates.
- Strict memory safety: the library target is built with `.strictMemorySafety()` and has no warnings; `Arena` and `Pool` are `@safe`, and `unsafePointer(at:)`, `Pool.unsafeGet` and `Pool.unsafeSet` are `@unsafe`. Three more compile checks cover this. Further compile checks cover `AnyBitPattern` (a `Bool` and an enum are rejected, a user type can conform) and an arena held in a class property.

### Changed
- **Breaking:** `Arena.allocate(_:count:)` now takes `T: AnyBitPattern` instead of `T: BitwiseCopyable`. An independent read-through of the code found that safe code could read uninitialized memory as a `Bool`, an enum or a pointer, which have invalid bit patterns. The new `AnyBitPattern` protocol is adopted by the integer and floating point types (and `Int128`, `UInt128`); `Bool`, enums and pointers are rejected at compile time. SIMD vector types are not conformed by default.
- **Minimum toolchain is Swift 6.2** (`swift-tools-version: 6.2`), because spans that borrow the arena need lifetime
  dependencies. Support for Swift 6.0 and 6.1, added earlier in this unreleased series, is dropped again.
- `ScopeGuard` documentation says that `_ = ScopeGuard { ... }` runs the closure at once.
- `Arena.pointer(at:)` is renamed `Arena.unsafePointer(at:)`.
- The arena cursor now lives in the block (16 bytes of header), so that allocation can go through a shared borrow.
  Measured: the unsafe `alloc` loop in the harness is about 15 % slower than before (docs/RESULTS.md, section 8).
- The package enables the experimental `Lifetimes` feature for its own target.
- `allocateBytes` returns `MutableSpan<UInt8>`, not `MutableRawSpan`, because reading a `MutableRawSpan` from a borrowed arena crashed the Swift 6.2.4 optimizer on Linux.

## 0.1.1 (2026-12-11)

The tags and release pages of 0.1.0 and 0.1.1 were removed on 2026-12-11 (the owner knows of no users). The
commits stay in the history: 0.1.0 is `41eed5b`, 0.1.1 is `2ee2501`.

No code changes. License change only.

### Changed
- The license is now Apache License 2.0. Version 0.1.0 was published under the MIT license, and the code of that
  version stays available under those terms.

## 0.1.0 (2026-12-11)

First release. Experimental. First implementation of SPEC.md v0.1 in Swift.

### Added
- `Arena`: bump allocator over one block, noncopyable, offsets as results (SPEC section 3).
- `Pool<Element>`: fixed capacity pool with generational handles and a LIFO free list (SPEC section 4).
- `ScopeGuard`: runs a closure when its single owner ends.
- Typed errors `ArenaError` and `PoolError` (typed `throws`, no existential boxing).
- Conformance test that runs every case in `vectors/`.
- Model-based randomized tests, AddressSanitizer run, and a pass/fail zero reference counting check.

### Known limits
- Thread safety is not provided: one owner, external synchronization if shared.
- Capacity is fixed at creation. Element types must be `BitwiseCopyable`.
- The hot methods are `@inlinable`, so their bodies are part of the module interface.
- Tested on macOS and Linux only. Windows is not supported yet (a clear build error says so).
